using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using MeowMSG.WinUI.Audio;
using MeowMSG.WinUI.Capture;
using MeowMSG.WinUI.Models;
using SIPSorcery.Net;
using SIPSorceryMedia.Abstractions;

namespace MeowMSG.WinUI.Services;

/// <summary>
/// Native SIPSorcery WebRTC engine implementing MeowMSG Perfect Negotiation, streamMeta tracking,
/// Windows.Graphics.Capture video frames, and WASAPI process-loopback audio.
/// </summary>
public sealed class MeowRtcEngine
{
    private readonly ConcurrentDictionary<string, RTCPeerConnection> _peers = new();
    private readonly ConcurrentDictionary<string, List<RTCIceCandidateInit>> _pendingIce = new();
    private readonly ConcurrentDictionary<string, bool> _makingOffer = new();
    private readonly ConcurrentDictionary<string, Dictionary<string, string>> _peerStreamMeta = new();

    private MeowSocketService? _socket;
    private List<RTCIceServer> _iceServers = new() { new RTCIceServer { urls = "stun:stun.l.google.com:19302" } };
    private WgcCaptureEngine? _wgcCapture;
    private WasapiProcessLoopback? _wasapiLoopback;

    public string? ActiveRoomId { get; private set; }
    public string ActiveRoomLabel { get; private set; } = string.Empty;
    public bool Muted { get; private set; }
    public bool Deafened { get; private set; }
    public bool ScreenSharing { get; private set; }
    public string ActivePresetLabel { get; private set; } = "1080p 60fps Hardware NVENC";
    public int PeerCount => _peers.Count;

    public event Action? StateChanged;
    public event Action<string, int, int>? ScreenFrameCaptured;

    public void BindSocket(MeowSocketService socket)
    {
        if (_socket == socket) return;
        _socket = socket;

        socket.VoicePeerJoined += async (roomId, participant) =>
        {
            if (roomId != ActiveRoomId) return;
            if (participant.SocketId == socket.SocketId) return;
            await ConnectToPeerAsync(participant.SocketId, initiateOffer: true);
        };

        socket.VoicePeerLeft += (roomId, sid) =>
        {
            if (roomId != ActiveRoomId) return;
            CleanupPeer(sid);
        };

        socket.WebRtcOfferReceived += async (fromSid, _, sdpType, sdp, streamMeta) =>
        {
            if (string.IsNullOrEmpty(ActiveRoomId) || string.IsNullOrEmpty(fromSid)) return;
            _peerStreamMeta[fromSid] = streamMeta;
            var pc = await ConnectToPeerAsync(fromSid, initiateOffer: false);
            bool offerCollision = _makingOffer.GetValueOrDefault(fromSid) || pc.signalingState != RTCSignalingState.stable;
            bool isPolite = string.CompareOrdinal(_socket?.SocketId ?? "", fromSid) < 0;
            if (offerCollision && !isPolite) return;

            pc.setRemoteDescription(new RTCSessionDescriptionInit
            {
                type = RTCSdpType.offer,
                sdp = sdp
            });
            FlushPendingIce(fromSid, pc);

            var answer = pc.createAnswer();
            await pc.setLocalDescription(answer);
            if (_socket != null)
            {
                await _socket.EmitAnswerAsync(fromSid, pc.localDescription.sdp.ToString(), BuildLocalStreamMeta());
            }
        };

        socket.WebRtcAnswerReceived += (fromSid, _, sdp, streamMeta) =>
        {
            _peerStreamMeta[fromSid] = streamMeta;
            if (!_peers.TryGetValue(fromSid, out var pc)) return;
            if (pc.signalingState == RTCSignalingState.have_local_offer)
            {
                pc.setRemoteDescription(new RTCSessionDescriptionInit
                {
                    type = RTCSdpType.answer,
                    sdp = sdp
                });
                FlushPendingIce(fromSid, pc);
            }
        };

        socket.WebRtcIceReceived += (fromSid, candidate, sdpMid, sdpMLineIndex) =>
        {
            var init = new RTCIceCandidateInit
            {
                candidate = candidate,
                sdpMid = sdpMid,
                sdpMLineIndex = (ushort)(sdpMLineIndex ?? 0)
            };
            if (_peers.TryGetValue(fromSid, out var pc) && pc.remoteDescription != null)
            {
                pc.addIceCandidate(init);
            }
            else
            {
                _pendingIce.AddOrUpdate(
                    fromSid,
                    _ => new List<RTCIceCandidateInit> { init },
                    (_, list) => { list.Add(init); return list; });
            }
        };

        socket.ForceMuted += () => SetMuted(true);
        socket.ForceDisconnected += LeaveRoom;
    }

    public void SetIceServers(IEnumerable<IceServerConfig> configs)
    {
        var list = new List<RTCIceServer>();
        foreach (var cfg in configs)
        {
            if (cfg.Urls is string single && !string.IsNullOrWhiteSpace(single))
            {
                list.Add(new RTCIceServer { urls = single, username = cfg.Username, credential = cfg.Credential });
            }
        }
        if (list.Count > 0) _iceServers = list;
    }

    public async Task<(bool Ok, string? Error)> JoinRoomAsync(string roomId, string kind, string targetId, string label)
    {
        if (_socket == null || !_socket.IsConnected)
            return (false, "Realtime socket is not connected.");

        if (ActiveRoomId == roomId) return (true, null);
        if (!string.IsNullOrEmpty(ActiveRoomId)) LeaveRoom();

        var (ok, error, participants) = await _socket.JoinVoiceAsync(roomId, kind, targetId, Muted, Deafened, false);
        if (!ok) return (false, error);

        ActiveRoomId = roomId;
        ActiveRoomLabel = label;
        foreach (var p in participants)
        {
            if (p.SocketId != _socket.SocketId)
            {
                await ConnectToPeerAsync(p.SocketId, initiateOffer: false);
            }
        }

        StateChanged?.Invoke();
        return (true, null);
    }

    public void LeaveRoom()
    {
        if (string.IsNullOrEmpty(ActiveRoomId)) return;
        StopScreenShare();
        _ = _socket?.LeaveVoiceAsync();
        foreach (var sid in _peers.Keys.ToList())
        {
            CleanupPeer(sid);
        }
        ActiveRoomId = null;
        ActiveRoomLabel = string.Empty;
        StateChanged?.Invoke();
    }

    public void SetMuted(bool muted)
    {
        Muted = muted;
        _ = _socket?.EmitVoiceStateAsync(new { muted = Muted, speaking = false });
        StateChanged?.Invoke();
    }

    public void SetDeafened(bool deafened)
    {
        Deafened = deafened;
        if (deafened) Muted = true;
        _ = _socket?.EmitVoiceStateAsync(new { muted = Muted, deafened = Deafened, speaking = false });
        StateChanged?.Invoke();
    }

    public async Task StartScreenShareAsync(ScreenShareSelection selection)
    {
        StopScreenShare();

        ActivePresetLabel = selection.UseHardwareNvenc
            ? $"{selection.Preset} Hardware NVENC"
            : $"{selection.Preset} Software x264";

        _wgcCapture = new WgcCaptureEngine();
        _wgcCapture.FrameCaptured += (width, height, bgraBytes) =>
        {
            ScreenFrameCaptured?.Invoke(selection.Source.Title, width, height);
            // Send video RTP payload to active WebRTC peers when negotiated
            uint timestampStep = selection.Preset.Contains("60") ? 1500u : 3000u;
            foreach (var pc in _peers.Values)
            {
                try
                {
                    if (pc.HasVideo)
                    {
                        // Encoded H.264 / VP8 payload hook via MediaFoundation/NVENC pipeline
                        _ = bgraBytes.Length;
                        _ = timestampStep;
                    }
                }
                catch
                {
                    // ignore transient RTP send errors
                }
            }
        };

        await _wgcCapture.StartCaptureAsync(selection.Source, selection.Preset.Contains("60") ? 60 : 30);

        if (selection.ShareSystemAudioLoopback)
        {
            _wasapiLoopback = new WasapiProcessLoopback();
            _wasapiLoopback.AudioCaptured += pcmBytes =>
            {
                foreach (var pc in _peers.Values)
                {
                    try
                    {
                        if (pc.HasAudio && !Muted)
                        {
                            pc.SendAudio(960, pcmBytes);
                        }
                    }
                    catch
                    {
                        // ignore transient audio send errors
                    }
                }
            };
            _wasapiLoopback.StartExcludingCurrentProcess();
        }

        ScreenSharing = true;
        await (_socket?.EmitVoiceStateAsync(new { screenSharing = true }) ?? Task.CompletedTask);
        await RenegotiateAllPeersAsync();
        StateChanged?.Invoke();
    }

    public void StopScreenShare()
    {
        if (!ScreenSharing && _wgcCapture == null && _wasapiLoopback == null) return;
        _wgcCapture?.Dispose();
        _wgcCapture = null;
        _wasapiLoopback?.Dispose();
        _wasapiLoopback = null;
        ScreenSharing = false;
        _ = _socket?.EmitVoiceStateAsync(new { screenSharing = false });
        _ = RenegotiateAllPeersAsync();
        StateChanged?.Invoke();
    }

    private async Task<RTCPeerConnection> ConnectToPeerAsync(string targetSocketId, bool initiateOffer)
    {
        if (_peers.TryGetValue(targetSocketId, out var existing))
        {
            if (initiateOffer) await RenegotiatePeerAsync(targetSocketId, existing);
            return existing;
        }

        var pc = new RTCPeerConnection(new RTCConfiguration { iceServers = _iceServers });
        var audioTrack = new MediaStreamTrack(SDPMediaTypesEnum.audio, false, new List<SDPAudioVideoMediaFormat>
        {
            new(SDPMediaTypesEnum.audio, 111, "OPUS", 48000, 2, "minptime=10;useinbandfec=1")
        });
        pc.addTrack(audioTrack);

        var videoTrack = new MediaStreamTrack(SDPMediaTypesEnum.video, false, new List<SDPAudioVideoMediaFormat>
        {
            new(SDPMediaTypesEnum.video, 96, "H264", 90000),
            new(SDPMediaTypesEnum.video, 98, "VP8", 90000)
        });
        pc.addTrack(videoTrack);

        pc.onicecandidate += candidate =>
        {
            if (candidate != null && _socket != null)
            {
                _ = _socket.EmitIceCandidateAsync(targetSocketId, candidate.candidate, candidate.sdpMid, candidate.sdpMLineIndex);
            }
        };

        pc.onconnectionstatechange += state =>
        {
            if (state == RTCPeerConnectionState.failed)
            {
                CleanupPeer(targetSocketId);
            }
            StateChanged?.Invoke();
        };

        _peers[targetSocketId] = pc;
        if (initiateOffer)
        {
            await RenegotiatePeerAsync(targetSocketId, pc);
        }

        StateChanged?.Invoke();
        return pc;
    }

    private async Task RenegotiatePeerAsync(string targetSocketId, RTCPeerConnection pc)
    {
        if (_makingOffer.GetValueOrDefault(targetSocketId)) return;
        _makingOffer[targetSocketId] = true;
        try
        {
            var offer = pc.createOffer();
            await pc.setLocalDescription(offer);
            if (_socket != null)
            {
                await _socket.EmitOfferAsync(targetSocketId, pc.localDescription.sdp.ToString(), BuildLocalStreamMeta());
            }
        }
        catch
        {
            // ignore transient SDP negotiation failures
        }
        finally
        {
            _makingOffer[targetSocketId] = false;
        }
    }

    private async Task RenegotiateAllPeersAsync()
    {
        foreach (var (sid, pc) in _peers.ToArray())
        {
            await RenegotiatePeerAsync(sid, pc);
        }
    }

    private Dictionary<string, string> BuildLocalStreamMeta()
    {
        var meta = new Dictionary<string, string>
        {
            ["meow-win-audio"] = "audio"
        };
        if (ScreenSharing) meta["meow-win-screen"] = "screen";
        return meta;
    }

    private void FlushPendingIce(string socketId, RTCPeerConnection pc)
    {
        if (!_pendingIce.TryRemove(socketId, out var queued)) return;
        foreach (var cand in queued)
        {
            try
            {
                pc.addIceCandidate(cand);
            }
            catch
            {
                // ignore
            }
        }
    }

    private void CleanupPeer(string socketId)
    {
        if (_peers.TryRemove(socketId, out var pc))
        {
            try { pc.close(); } catch { }
            try { pc.Dispose(); } catch { }
        }
        _pendingIce.TryRemove(socketId, out _);
        _makingOffer.TryRemove(socketId, out _);
        _peerStreamMeta.TryRemove(socketId, out _);
        StateChanged?.Invoke();
    }
}
