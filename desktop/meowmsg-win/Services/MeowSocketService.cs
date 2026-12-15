using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading.Tasks;
using MeowMSG.WinUI.Models;
using SocketIOClient;
using SocketIOClient.Transport;

namespace MeowMSG.WinUI.Services;

public sealed class MeowSocketService
{
    private SocketIOClient.SocketIO? _socket;

    public string? SocketId => _socket?.Id;
    public bool IsConnected => _socket?.Connected == true;

    public event Action? Connected;
    public event Action<string>? Disconnected;
    public event Action<MessageRecord>? MessageReceived;
    public event Action<string, string, string>? MentionReceived;
    public event Action<string, string, string, bool>? IncomingCall;
    public event Action<string, List<VoiceParticipant>>? VoiceRosterUpdated;
    public event Action<string, VoiceParticipant>? VoicePeerJoined;
    public event Action<string, string>? VoicePeerLeft;
    public event Action<string, string, string, string, Dictionary<string, string>>? WebRtcOfferReceived;
    public event Action<string, string, string, Dictionary<string, string>>? WebRtcAnswerReceived;
    public event Action<string, string, string?, int?>? WebRtcIceReceived;
    public event Action? ForceMuted;
    public event Action? ForceDisconnected;
    public event Action<string, RpcActivity?>? RpcActivityUpdated;

    public async Task ConnectAsync(string sessionToken)
    {
        await DisconnectAsync();

        var options = new SocketIOOptions
        {
            Transport = TransportProtocol.WebSocket,
            Reconnection = true,
            ReconnectionDelay = 1000,
            ReconnectionDelayMax = 5000,
            Auth = new Dictionary<string, string> { ["token"] = sessionToken },
            ExtraHeaders = new Dictionary<string, string>
            {
                ["Cookie"] = $"meowmsg_sid={sessionToken}",
                ["Authorization"] = $"Bearer {sessionToken}",
                ["Origin"] = MeowApiClient.Origin,
                ["User-Agent"] = MeowApiClient.UserAgentHeader
            }
        };

        _socket = new SocketIOClient.SocketIO(new Uri(MeowApiClient.Origin), options);

        _socket.OnConnected += (_, _) => Connected?.Invoke();
        _socket.OnDisconnected += (_, reason) => Disconnected?.Invoke(reason ?? "disconnected");

        _socket.On("message:new", response =>
        {
            try
            {
                var msg = response.GetValue<MessageRecord>();
                if (msg != null) MessageReceived?.Invoke(msg);
            }
            catch
            {
                // ignore malformed payload
            }
        });

        _socket.On("mention:new", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string title = el.TryGetProperty("authorDisplayName", out var a) ? a.GetString() ?? "Mention" : "Mention";
                string body = el.TryGetProperty("excerpt", out var b) ? b.GetString() ?? "" : "Mentioned you";
                string? chId = el.TryGetProperty("channelId", out var c) ? c.GetString() : null;
                MentionReceived?.Invoke(title, body, chId ?? "");
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("call:incoming", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string dmId = el.GetProperty("dmThreadId").GetString() ?? "";
                bool withVideo = el.TryGetProperty("withVideo", out var wv) && wv.GetBoolean();
                var caller = el.GetProperty("caller");
                string callerId = caller.GetProperty("id").GetString() ?? "";
                string callerName = caller.GetProperty("displayName").GetString() ?? "Caller";
                IncomingCall?.Invoke(dmId, callerId, callerName, withVideo);
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("voice:roster", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string roomId = el.GetProperty("roomId").GetString() ?? "";
                var list = el.GetProperty("participants").Deserialize<List<VoiceParticipant>>() ?? new();
                VoiceRosterUpdated?.Invoke(roomId, list);
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("voice:peerJoined", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string roomId = el.GetProperty("roomId").GetString() ?? "";
                var p = el.GetProperty("participant").Deserialize<VoiceParticipant>();
                if (p != null) VoicePeerJoined?.Invoke(roomId, p);
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("voice:peerLeft", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string roomId = el.GetProperty("roomId").GetString() ?? "";
                string sid = el.GetProperty("socketId").GetString() ?? "";
                VoicePeerLeft?.Invoke(roomId, sid);
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("webrtc:offer", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string fromSid = el.GetProperty("fromSocketId").GetString() ?? "";
                string fromUid = el.GetProperty("fromUserId").GetString() ?? "";
                var sdpObj = el.GetProperty("sdp");
                string sdpType = sdpObj.GetProperty("type").GetString() ?? "offer";
                string sdp = sdpObj.GetProperty("sdp").GetString() ?? "";
                var meta = el.TryGetProperty("streamMeta", out var sm)
                    ? sm.Deserialize<Dictionary<string, string>>() ?? new()
                    : new Dictionary<string, string>();
                WebRtcOfferReceived?.Invoke(fromSid, fromUid, sdpType, sdp, meta);
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("webrtc:answer", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string fromSid = el.GetProperty("fromSocketId").GetString() ?? "";
                var sdpObj = el.GetProperty("sdp");
                string sdpType = sdpObj.GetProperty("type").GetString() ?? "answer";
                string sdp = sdpObj.GetProperty("sdp").GetString() ?? "";
                var meta = el.TryGetProperty("streamMeta", out var sm)
                    ? sm.Deserialize<Dictionary<string, string>>() ?? new()
                    : new Dictionary<string, string>();
                WebRtcAnswerReceived?.Invoke(fromSid, sdpType, sdp, meta);
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("webrtc:ice-candidate", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string fromSid = el.GetProperty("fromSocketId").GetString() ?? "";
                var candObj = el.GetProperty("candidate");
                string cand = candObj.TryGetProperty("candidate", out var c) ? c.GetString() ?? "" : "";
                string? sdpMid = candObj.TryGetProperty("sdpMid", out var m) ? m.GetString() : null;
                int? sdpMLineIndex = candObj.TryGetProperty("sdpMLineIndex", out var idx) && idx.ValueKind == JsonValueKind.Number
                    ? idx.GetInt32()
                    : null;
                WebRtcIceReceived?.Invoke(fromSid, cand, sdpMid, sdpMLineIndex);
            }
            catch
            {
                // ignore
            }
        });

        _socket.On("voice:forceMuted", _ => ForceMuted?.Invoke());
        _socket.On("voice:forceDisconnected", _ => ForceDisconnected?.Invoke());

        _socket.On("presence:activity_update", response =>
        {
            try
            {
                var el = response.GetValue<JsonElement>();
                string uid = el.GetProperty("userId").GetString() ?? "";
                var act = el.TryGetProperty("activity", out var a) && a.ValueKind != JsonValueKind.Null
                    ? a.Deserialize<RpcActivity>()
                    : null;
                RpcActivityUpdated?.Invoke(uid, act);
            }
            catch
            {
                // ignore
            }
        });

        await _socket.ConnectAsync();
    }

    public async Task DisconnectAsync()
    {
        if (_socket != null)
        {
            try
            {
                await _socket.DisconnectAsync();
                _socket.Dispose();
            }
            catch
            {
                // ignore
            }
            _socket = null;
        }
    }

    public async Task JoinRoomAsync(string kind, string id)
    {
        if (_socket?.Connected == true)
        {
            await _socket.EmitAsync("room:join", new { kind, id });
        }
    }

    public async Task<(bool Ok, string? Error, List<VoiceParticipant> Participants)> JoinVoiceAsync(
        string roomId,
        string kind,
        string targetId,
        bool muted,
        bool deafened,
        bool cameraOn)
    {
        if (_socket?.Connected != true)
        {
            return (false, "Realtime socket not connected", new());
        }

        var tcs = new TaskCompletionSource<(bool, string?, List<VoiceParticipant>)>();
        await _socket.EmitAsync("voice:join", resp =>
        {
            try
            {
                var el = resp.GetValue<JsonElement>();
                bool ok = el.TryGetProperty("ok", out var o) && o.GetBoolean();
                string? err = el.TryGetProperty("error", out var e) ? e.GetString() : null;
                var list = el.TryGetProperty("participants", out var p)
                    ? p.Deserialize<List<VoiceParticipant>>() ?? new()
                    : new List<VoiceParticipant>();
                tcs.TrySetResult((ok, err, list));
            }
            catch (Exception ex)
            {
                tcs.TrySetResult((false, ex.Message, new()));
            }
        }, new { roomId, kind, targetId, muted, deafened, cameraOn });

        return await tcs.Task;
    }

    public Task LeaveVoiceAsync() =>
        _socket?.Connected == true ? _socket.EmitAsync("voice:leave") : Task.CompletedTask;

    public Task EmitVoiceStateAsync(object state) =>
        _socket?.Connected == true ? _socket.EmitAsync("voice:state", state) : Task.CompletedTask;

    public Task EmitOfferAsync(string targetSocketId, string sdp, Dictionary<string, string> streamMeta) =>
        _socket?.Connected == true
            ? _socket.EmitAsync("webrtc:offer", new
            {
                targetSocketId,
                sdp = new { type = "offer", sdp },
                streamMeta
            })
            : Task.CompletedTask;

    public Task EmitAnswerAsync(string targetSocketId, string sdp, Dictionary<string, string> streamMeta) =>
        _socket?.Connected == true
            ? _socket.EmitAsync("webrtc:answer", new
            {
                targetSocketId,
                sdp = new { type = "answer", sdp },
                streamMeta
            })
            : Task.CompletedTask;

    public Task EmitIceCandidateAsync(string targetSocketId, string candidate, string? sdpMid, int? sdpMLineIndex) =>
        _socket?.Connected == true
            ? _socket.EmitAsync("webrtc:ice-candidate", new
            {
                targetSocketId,
                candidate = new { candidate, sdpMid, sdpMLineIndex }
            })
            : Task.CompletedTask;

    public Task AcceptCallAsync(string callerUserId, string dmThreadId) =>
        _socket?.Connected == true
            ? _socket.EmitAsync("call:accept", new { callerUserId, dmThreadId })
            : Task.CompletedTask;

    public Task DeclineCallAsync(string callerUserId, string dmThreadId) =>
        _socket?.Connected == true
            ? _socket.EmitAsync("call:decline", new { callerUserId, dmThreadId })
            : Task.CompletedTask;
}
