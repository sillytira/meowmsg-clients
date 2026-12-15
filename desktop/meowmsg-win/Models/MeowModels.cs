using System;
using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace MeowMSG.WinUI.Models;

public sealed class AuthUser
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("username")] public string Username { get; set; } = string.Empty;
    [JsonPropertyName("discriminator")] public string Discriminator { get; set; } = "0000";
    [JsonPropertyName("handle")] public string Handle { get; set; } = string.Empty;
    [JsonPropertyName("displayName")] public string DisplayName { get; set; } = string.Empty;
    [JsonPropertyName("avatarUrl")] public string? AvatarUrl { get; set; }
    [JsonPropertyName("presence")] public string Presence { get; set; } = "online";
    [JsonPropertyName("e2eePublicKey")] public string? E2eePublicKey { get; set; }
    [JsonPropertyName("e2eeSigningPublicKey")] public string? E2eeSigningPublicKey { get; set; }
    [JsonPropertyName("e2eeKeyFingerprint")] public string? E2eeKeyFingerprint { get; set; }
    [JsonPropertyName("e2eeAccountVault")] public string? E2eeAccountVault { get; set; }
}

public sealed class ServerSummary
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("name")] public string Name { get; set; } = string.Empty;
    [JsonPropertyName("iconUrl")] public string? IconUrl { get; set; }
    [JsonPropertyName("bannerColor")] public string BannerColor { get; set; } = "#FFB067";
    [JsonPropertyName("memberCount")] public int MemberCount { get; set; }
}

public sealed class ChannelModel
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("serverId")] public string ServerId { get; set; } = string.Empty;
    [JsonPropertyName("name")] public string Name { get; set; } = string.Empty;
    [JsonPropertyName("topic")] public string Topic { get; set; } = string.Empty;
    [JsonPropertyName("type")] public string Type { get; set; } = "text";
    [JsonPropertyName("isEncrypted")] public bool IsEncrypted { get; set; }
}

public sealed class ServerDetail
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("name")] public string Name { get; set; } = string.Empty;
    [JsonPropertyName("channels")] public List<ChannelModel> Channels { get; set; } = new();
}

public sealed class DmThreadSummary
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("name")] public string Name { get; set; } = string.Empty;
    [JsonPropertyName("isGroup")] public bool IsGroup { get; set; }
    [JsonPropertyName("peer")] public AuthUser? Peer { get; set; }
    [JsonPropertyName("isPeerVerified")] public bool IsPeerVerified { get; set; }
}

public sealed class MessageAuthor
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("username")] public string Username { get; set; } = string.Empty;
    [JsonPropertyName("displayName")] public string DisplayName { get; set; } = string.Empty;
    [JsonPropertyName("e2eeSigningPublicKey")] public string? E2eeSigningPublicKey { get; set; }
}

public sealed class MessageRecord
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("channelId")] public string? ChannelId { get; set; }
    [JsonPropertyName("dmThreadId")] public string? DmThreadId { get; set; }
    [JsonPropertyName("authorId")] public string AuthorId { get; set; } = string.Empty;
    [JsonPropertyName("author")] public MessageAuthor? Author { get; set; }
    [JsonPropertyName("content")] public string Content { get; set; } = string.Empty;
    [JsonPropertyName("isEncrypted")] public bool IsEncrypted { get; set; }
    [JsonPropertyName("ciphertext")] public string? Ciphertext { get; set; }
    [JsonPropertyName("iv")] public string? Iv { get; set; }
    [JsonPropertyName("signature")] public string? Signature { get; set; }
    [JsonPropertyName("senderKeyFingerprint")] public string? SenderKeyFingerprint { get; set; }
    [JsonPropertyName("createdAt")] public long CreatedAt { get; set; }
    [JsonIgnore] public string DisplayText { get; set; } = string.Empty;
    [JsonIgnore] public bool SignatureVerified { get; set; }
}

public sealed class VoiceParticipant
{
    [JsonPropertyName("userId")] public string UserId { get; set; } = string.Empty;
    [JsonPropertyName("socketId")] public string SocketId { get; set; } = string.Empty;
    [JsonPropertyName("username")] public string Username { get; set; } = string.Empty;
    [JsonPropertyName("displayName")] public string DisplayName { get; set; } = string.Empty;
    [JsonPropertyName("muted")] public bool Muted { get; set; }
    [JsonPropertyName("deafened")] public bool Deafened { get; set; }
    [JsonPropertyName("cameraOn")] public bool CameraOn { get; set; }
    [JsonPropertyName("screenSharing")] public bool ScreenSharing { get; set; }
    [JsonPropertyName("speaking")] public bool Speaking { get; set; }
}

public sealed class IceServerConfig
{
    [JsonPropertyName("urls")] public object? Urls { get; set; }
    [JsonPropertyName("username")] public string? Username { get; set; }
    [JsonPropertyName("credential")] public string? Credential { get; set; }
}

public sealed class RpcGame
{
    [JsonPropertyName("id")] public string Id { get; set; } = string.Empty;
    [JsonPropertyName("slug")] public string Slug { get; set; } = string.Empty;
    [JsonPropertyName("name")] public string Name { get; set; } = string.Empty;
    [JsonPropertyName("iconUrl")] public string? IconUrl { get; set; }
    [JsonPropertyName("executables")] public List<string> Executables { get; set; } = new();
    [JsonPropertyName("windowTitleHints")] public List<string> WindowTitleHints { get; set; } = new();
    [JsonPropertyName("category")] public string Category { get; set; } = "Game";
    [JsonPropertyName("isVerified")] public bool IsVerified { get; set; }
}

public sealed class RpcActivity
{
    [JsonPropertyName("gameId")] public string? GameId { get; set; }
    [JsonPropertyName("gameName")] public string GameName { get; set; } = string.Empty;
    [JsonPropertyName("details")] public string Details { get; set; } = string.Empty;
    [JsonPropertyName("state")] public string State { get; set; } = string.Empty;
    [JsonPropertyName("startedAt")] public long StartedAt { get; set; }
    [JsonPropertyName("updatedAt")] public long UpdatedAt { get; set; }
    [JsonPropertyName("source")] public string Source { get; set; } = string.Empty;
}

public enum CaptureSourceKind
{
    Application,
    Display,
    CaptureCard
}

public sealed class CaptureSourceItem
{
    public CaptureSourceKind Kind { get; set; }
    public string Title { get; set; } = string.Empty;
    public string Subtitle { get; set; } = string.Empty;
    public nint Handle { get; set; }
    public string DeviceId { get; set; } = string.Empty;
    public int Width { get; set; } = 1920;
    public int Height { get; set; } = 1080;
}

public sealed class ScreenShareSelection
{
    public CaptureSourceItem Source { get; set; } = new();
    public bool ShareSystemAudioLoopback { get; set; } = true;
    public bool UseHardwareNvenc { get; set; } = true;
    public string Preset { get; set; } = "1080p60";
}

public enum NotchKind
{
    Idle,
    DirectMessage,
    Mention,
    IncomingCall,
    ScreenShareLive
}

public sealed class NotchNotification
{
    public NotchKind Kind { get; set; } = NotchKind.Idle;
    public string Title { get; set; } = string.Empty;
    public string Body { get; set; } = string.Empty;
    public string? TargetRoomId { get; set; }
    public string? TargetKind { get; set; }
    public string? TargetId { get; set; }
    public string? CallerUserId { get; set; }
    public bool WithVideo { get; set; }
}
