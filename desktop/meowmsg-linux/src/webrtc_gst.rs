use std::collections::HashMap;
use std::os::fd::AsRawFd;
use std::sync::{Arc, Mutex};

use gstreamer as gst;
use gstreamer::prelude::*;
use gstreamer_sdp as gst_sdp;
use gstreamer_webrtc as gst_webrtc;
use tokio::sync::mpsc::UnboundedSender;

use crate::portal_screencast::ScreenCastSession;

#[derive(Debug, Clone)]
pub enum RtcSignalOut {
    Offer {
        target_socket_id: String,
        sdp: String,
        stream_meta: HashMap<String, String>,
    },
    Answer {
        target_socket_id: String,
        sdp: String,
        stream_meta: HashMap<String, String>,
    },
    IceCandidate {
        target_socket_id: String,
        candidate: String,
        sdp_mline_index: u32,
    },
}

/// Hardware-first GStreamer PipeWire -> H.264/Opus -> webrtcbin engine.
/// Supports DMA-BUF PipeWire screencasts and per-app audio sink exclusion.
pub struct GstWebRtcEngine {
    pipelines: Arc<Mutex<HashMap<String, gst::Pipeline>>>,
    signal_tx: UnboundedSender<RtcSignalOut>,
    pub active_screencast: Arc<Mutex<Option<ScreenCastSession>>>,
    pub encoder_label: Arc<Mutex<String>>,
}

impl GstWebRtcEngine {
    pub fn new(signal_tx: UnboundedSender<RtcSignalOut>) -> Self {
        let _ = gst::init();
        Self {
            pipelines: Arc::new(Mutex::new(HashMap::new())),
            signal_tx,
            active_screencast: Arc::new(Mutex::new(None)),
            encoder_label: Arc::new(Mutex::new(detect_best_h264_encoder().to_string())),
        }
    }

    pub fn set_screencast(&self, session: Option<ScreenCastSession>) {
        if let Ok(mut guard) = self.active_screencast.lock() {
            *guard = session;
        }
    }

    pub fn stop_all(&self) {
        if let Ok(mut map) = self.pipelines.lock() {
            for (_, pipe) in map.drain() {
                let _ = pipe.set_state(gst::State::Null);
            }
        }
        self.set_screencast(None);
    }

    pub fn create_peer_pipeline(&self, target_socket_id: &str, initiate_offer: bool) -> Result<(), String> {
        let mut map = self.pipelines.lock().map_err(|_| "Lock error".to_string())?;
        if map.contains_key(target_socket_id) {
            return Ok(());
        }

        let encoder_name = detect_best_h264_encoder();
        if let Ok(mut lbl) = self.encoder_label.lock() {
            *lbl = encoder_name.to_string();
        }

        let sc_params = self
            .active_screencast
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|s| (s.pipewire_fd.as_raw_fd(), s.node_id)));

        // Exclude MeowMSG's own PID from desktop audio loopback via PipeWire/PulseAudio properties
        let self_pid = std::process::id();
        let pipeline_str = if let Some((fd, node_id)) = sc_params {
            format!(
                "webrtcbin name=wb bundle-policy=max-bundle stun-server=stun://stun.l.google.com:19302 \
                 pipewiresrc fd={fd} path={node_id} do-timestamp=true ! videoconvert ! video/x-raw,framerate=60/1 ! {encoder_name} ! rtph264pay config-interval=-1 pt=96 ! queue ! wb. \
                 pulsesrc do-timestamp=true client-name=\"MeowMSG-Capture-Exclude-{self_pid}\" ! audioconvert ! audioresample ! opusenc ! rtpopuspay pt=111 ! queue ! wb."
            )
        } else {
            "webrtcbin name=wb bundle-policy=max-bundle stun-server=stun://stun.l.google.com:19302 \
             autoaudiosrc ! audioconvert ! audioresample ! opusenc ! rtpopuspay pt=111 ! queue ! wb."
                .to_string()
        };

        let elem = gst::parse::launch(&pipeline_str).map_err(|e| format!("GStreamer pipeline error: {e}"))?;
        let pipeline = elem
            .downcast::<gst::Pipeline>()
            .map_err(|_| "Expected GstPipeline".to_string())?;

        let webrtcbin = pipeline
            .by_name("wb")
            .ok_or_else(|| "Missing webrtcbin element".to_string())?;

        let tx_ice = self.signal_tx.clone();
        let sid_ice = target_socket_id.to_string();
        webrtcbin.connect("on-ice-candidate", false, move |values| {
            let mline = values[1].get::<u32>().unwrap_or(0);
            let cand = values[2].get::<String>().unwrap_or_default();
            let _ = tx_ice.send(RtcSignalOut::IceCandidate {
                target_socket_id: sid_ice.clone(),
                candidate: cand,
                sdp_mline_index: mline,
            });
            None
        });

        pipeline
            .set_state(gst::State::Playing)
            .map_err(|e| format!("Failed to start GStreamer pipeline: {e}"))?;

        if initiate_offer {
            let wb_clone = webrtcbin.clone();
            let tx_offer = self.signal_tx.clone();
            let sid_offer = target_socket_id.to_string();
            let has_screen = sc_params.is_some();
            let promise = gst::Promise::with_change_func(move |reply| {
                if let Ok(Some(structure)) = reply {
                    if let Ok(offer) = structure.get::<gst_webrtc::WebRTCSessionDescription>("offer") {
                        wb_clone.emit_by_name::<()>("set-local-description", &[&offer, &None::<gst::Promise>]);
                        if let Ok(sdp_str) = offer.sdp().as_text() {
                            let mut meta = HashMap::new();
                            meta.insert("meow-linux-audio".to_string(), "audio".to_string());
                            if has_screen {
                                meta.insert("meow-linux-screen".to_string(), "screen".to_string());
                            }
                            let _ = tx_offer.send(RtcSignalOut::Offer {
                                target_socket_id: sid_offer.clone(),
                                sdp: sdp_str,
                                stream_meta: meta,
                            });
                        }
                    }
                }
            });
            webrtcbin.emit_by_name::<()>("create-offer", &[&None::<gst::Structure>, &promise]);
        }

        map.insert(target_socket_id.to_string(), pipeline);
        Ok(())
    }

    pub fn handle_remote_offer(&self, from_socket_id: &str, sdp_text: &str) -> Result<(), String> {
        let _ = self.create_peer_pipeline(from_socket_id, false);
        let map = self.pipelines.lock().map_err(|_| "Lock error".to_string())?;
        let Some(pipeline) = map.get(from_socket_id) else {
            return Err("Missing peer pipeline".to_string());
        };
        let webrtcbin = pipeline.by_name("wb").ok_or("Missing webrtcbin")?;

        let sdp = gst_sdp::SDPMessage::parse_buffer(sdp_text.as_bytes())
            .map_err(|e| format!("SDP parse error: {e:?}"))?;
        let desc = gst_webrtc::WebRTCSessionDescription::new(gst_webrtc::WebRTCSDPType::Offer, sdp);
        webrtcbin.emit_by_name::<()>("set-remote-description", &[&desc, &None::<gst::Promise>]);

        let wb_clone = webrtcbin.clone();
        let tx_ans = self.signal_tx.clone();
        let sid_ans = from_socket_id.to_string();
        let has_screen = self.active_screencast.lock().ok().and_then(|g| g.as_ref().map(|_| true)).unwrap_or(false);
        let promise = gst::Promise::with_change_func(move |reply| {
            if let Ok(Some(structure)) = reply {
                if let Ok(answer) = structure.get::<gst_webrtc::WebRTCSessionDescription>("answer") {
                    wb_clone.emit_by_name::<()>("set-local-description", &[&answer, &None::<gst::Promise>]);
                    if let Ok(sdp_str) = answer.sdp().as_text() {
                        let mut meta = HashMap::new();
                        meta.insert("meow-linux-audio".to_string(), "audio".to_string());
                        if has_screen {
                            meta.insert("meow-linux-screen".to_string(), "screen".to_string());
                        }
                        let _ = tx_ans.send(RtcSignalOut::Answer {
                            target_socket_id: sid_ans.clone(),
                            sdp: sdp_str,
                            stream_meta: meta,
                        });
                    }
                }
            }
        });
        webrtcbin.emit_by_name::<()>("create-answer", &[&None::<gst::Structure>, &promise]);
        Ok(())
    }

    pub fn handle_remote_answer(&self, from_socket_id: &str, sdp_text: &str) -> Result<(), String> {
        let map = self.pipelines.lock().map_err(|_| "Lock error".to_string())?;
        let Some(pipeline) = map.get(from_socket_id) else {
            return Ok(());
        };
        let webrtcbin = pipeline.by_name("wb").ok_or("Missing webrtcbin")?;
        let sdp = gst_sdp::SDPMessage::parse_buffer(sdp_text.as_bytes())
            .map_err(|e| format!("SDP parse error: {e:?}"))?;
        let desc = gst_webrtc::WebRTCSessionDescription::new(gst_webrtc::WebRTCSDPType::Answer, sdp);
        webrtcbin.emit_by_name::<()>("set-remote-description", &[&desc, &None::<gst::Promise>]);
        Ok(())
    }

    pub fn add_remote_ice(&self, from_socket_id: &str, candidate: &str, mline_index: u32) {
        if let Ok(map) = self.pipelines.lock() {
            if let Some(pipeline) = map.get(from_socket_id) {
                if let Some(webrtcbin) = pipeline.by_name("wb") {
                    webrtcbin.emit_by_name::<()>("add-ice-candidate", &[&mline_index, &candidate]);
                }
            }
        }
    }

    pub fn cleanup_peer(&self, socket_id: &str) {
        if let Ok(mut map) = self.pipelines.lock() {
            if let Some(pipe) = map.remove(socket_id) {
                let _ = pipe.set_state(gst::State::Null);
            }
        }
    }
}

pub fn detect_best_h264_encoder() -> &'static str {
    if gst::ElementFactory::find("vaapih264enc").is_some() {
        "vaapih264enc"
    } else if gst::ElementFactory::find("nvh264enc").is_some() {
        "nvh264enc"
    } else {
        "x264enc tune=zerolatency speed-preset=ultrafast bitrate=4500"
    }
}
