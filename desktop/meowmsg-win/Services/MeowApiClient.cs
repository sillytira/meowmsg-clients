using System;
using System.Collections.Generic;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using MeowMSG.WinUI.Models;

namespace MeowMSG.WinUI.Services;

public sealed record LoginResult(
    bool Ok,
    bool Requires2fa = false,
    string? Error = null,
    AuthUser? User = null,
    string? SessionToken = null,
    string? RpcToken = null);

public sealed class MeowApiClient
{
    public const string Origin = "https://meow.tira.cat";
    public const string UserAgentHeader = "MeowMSGDesktop/2.0.0-winui3";

    private readonly HttpClient _http;

    public string? SessionToken { get; private set; }
    public string? RpcToken { get; private set; }
    public AuthUser? CurrentUser { get; private set; }

    public MeowApiClient()
    {
        _http = new HttpClient(new HttpClientHandler { UseCookies = false })
        {
            BaseAddress = new Uri(Origin),
            Timeout = TimeSpan.FromSeconds(15)
        };
        _http.DefaultRequestHeaders.UserAgent.ParseAdd(UserAgentHeader);
        _http.DefaultRequestHeaders.Add("Origin", Origin);
        _http.DefaultRequestHeaders.Add("x-meow-client", "desktop-winui3");

        var vault = CredentialVault.Load();
        SessionToken = vault.SessionToken;
        RpcToken = vault.RpcToken;
    }

    public void SetTokens(string? sessionToken, string? rpcToken)
    {
        SessionToken = sessionToken;
        RpcToken = rpcToken;
        var vault = CredentialVault.Load();
        vault.SessionToken = sessionToken;
        vault.RpcToken = rpcToken;
        CredentialVault.Save(vault);
    }

    private HttpRequestMessage BuildRequest(HttpMethod method, string path, object? body = null)
    {
        var req = new HttpRequestMessage(method, $"/api{path}");
        if (!string.IsNullOrEmpty(SessionToken))
        {
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", SessionToken);
            req.Headers.Add("Cookie", $"meowmsg_sid={SessionToken}");
        }
        if (!string.IsNullOrEmpty(RpcToken))
        {
            req.Headers.Add("x-meow-rpc-token", RpcToken);
        }
        if (body != null)
        {
            req.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        }
        return req;
    }

    public async Task<LoginResult> LoginAsync(string identifier, string password, string? totpCode = null, string? recoveryCode = null)
    {
        var payload = new Dictionary<string, object?>
        {
            ["identifier"] = identifier.Trim(),
            ["password"] = password,
            ["returnToken"] = true
        };
        if (!string.IsNullOrWhiteSpace(totpCode)) payload["totpCode"] = totpCode.Trim();
        if (!string.IsNullOrWhiteSpace(recoveryCode)) payload["recoveryCode"] = recoveryCode.Trim();

        try
        {
            using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Post, "/auth/login", payload));
            string raw = await resp.Content.ReadAsStringAsync();
            using var doc = JsonDocument.Parse(raw);
            var root = doc.RootElement;

            if ((root.TryGetProperty("requires2fa", out var r2) && r2.GetBoolean()) ||
                (root.TryGetProperty("requires3fa", out var r3) && r3.GetBoolean()))
            {
                return new LoginResult(false, Requires2fa: true, Error: "Two-factor authentication code required.");
            }

            if (!resp.IsSuccessStatusCode)
            {
                string err = root.TryGetProperty("error", out var e) ? e.GetString() ?? "Login failed" : "Login failed";
                return new LoginResult(false, Error: err);
            }

            var user = root.GetProperty("user").Deserialize<AuthUser>();
            string token = root.TryGetProperty("sessionToken", out var tok) ? tok.GetString() ?? "" : "";
            CurrentUser = user;
            SetTokens(token, RpcToken);

            string? mintedRpc = await MintRpcTokenAsync();
            if (!string.IsNullOrEmpty(mintedRpc))
            {
                SetTokens(token, mintedRpc);
            }

            return new LoginResult(true, User: user, SessionToken: token, RpcToken: RpcToken);
        }
        catch (Exception ex)
        {
            return new LoginResult(false, Error: ex.Message);
        }
    }

    public async Task<AuthUser?> FetchMeAsync()
    {
        if (string.IsNullOrEmpty(SessionToken)) return null;
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, "/auth/me"));
        if (!resp.IsSuccessStatusCode) return null;
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        CurrentUser = doc.RootElement.GetProperty("user").Deserialize<AuthUser>();
        return CurrentUser;
    }

    public async Task<List<IceServerConfig>> FetchIceServersAsync()
    {
        try
        {
            using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, "/auth/bootstrap"));
            if (!resp.IsSuccessStatusCode) return new();
            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
            if (doc.RootElement.TryGetProperty("iceServers", out var ice))
            {
                return ice.Deserialize<List<IceServerConfig>>() ?? new();
            }
        }
        catch
        {
            // fallback to default STUN
        }
        return new();
    }

    public async Task<string?> MintRpcTokenAsync()
    {
        try
        {
            using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Post, "/rpc/token"));
            if (!resp.IsSuccessStatusCode) return null;
            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
            return doc.RootElement.TryGetProperty("rpcToken", out var rt) ? rt.GetString() : null;
        }
        catch
        {
            return null;
        }
    }

    public async Task<List<ServerSummary>> FetchServersAsync()
    {
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, "/servers"));
        resp.EnsureSuccessStatusCode();
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.GetProperty("servers").Deserialize<List<ServerSummary>>() ?? new();
    }

    public async Task<ServerDetail?> FetchServerDetailAsync(string serverId)
    {
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, $"/servers/{Uri.EscapeDataString(serverId)}"));
        if (!resp.IsSuccessStatusCode) return null;
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.GetProperty("server").Deserialize<ServerDetail>();
    }

    public async Task<List<DmThreadSummary>> FetchDmsAsync()
    {
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, "/dms"));
        resp.EnsureSuccessStatusCode();
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.GetProperty("dms").Deserialize<List<DmThreadSummary>>() ?? new();
    }

    public async Task<List<MessageRecord>> FetchChannelMessagesAsync(string channelId, int limit = 50)
    {
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, $"/channels/{Uri.EscapeDataString(channelId)}/messages?limit={limit}"));
        resp.EnsureSuccessStatusCode();
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.GetProperty("messages").Deserialize<List<MessageRecord>>() ?? new();
    }

    public async Task<List<MessageRecord>> FetchDmMessagesAsync(string dmId, int limit = 50)
    {
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, $"/dms/{Uri.EscapeDataString(dmId)}/messages?limit={limit}"));
        resp.EnsureSuccessStatusCode();
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.GetProperty("messages").Deserialize<List<MessageRecord>>() ?? new();
    }

    public async Task<MessageRecord?> SendChannelMessageAsync(string channelId, string content)
    {
        var body = new { content, isEncrypted = false };
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Post, $"/channels/{Uri.EscapeDataString(channelId)}/messages", body));
        if (!resp.IsSuccessStatusCode) return null;
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.TryGetProperty("message", out var m) ? m.Deserialize<MessageRecord>() : null;
    }

    public async Task<MessageRecord?> SendDmMessageAsync(
        string dmId,
        string content,
        bool isEncrypted = false,
        string? ciphertext = null,
        string? iv = null,
        string? signature = null,
        string? senderKeyFingerprint = null)
    {
        var body = new
        {
            content,
            isEncrypted,
            ciphertext,
            iv,
            signature,
            senderKeyFingerprint
        };
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Post, $"/dms/{Uri.EscapeDataString(dmId)}/messages", body));
        if (!resp.IsSuccessStatusCode) return null;
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.TryGetProperty("message", out var m) ? m.Deserialize<MessageRecord>() : null;
    }

    public async Task<string?> FetchE2eeBackupAsync()
    {
        try
        {
            using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, "/users/me/e2ee-backup"));
            if (!resp.IsSuccessStatusCode) return null;
            using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
            return doc.RootElement.TryGetProperty("accountVault", out var av) ? av.GetString() : null;
        }
        catch
        {
            return null;
        }
    }

    public async Task PublishE2eeKeysAsync(string ecdhPubB64, string ecdsaPubB64, string fingerprint, string? accountVault = null)
    {
        var body = new Dictionary<string, object?>
        {
            ["publicKey"] = ecdhPubB64,
            ["signingPublicKey"] = ecdsaPubB64,
            ["fingerprint"] = fingerprint
        };
        if (!string.IsNullOrWhiteSpace(accountVault))
        {
            body["accountVault"] = accountVault;
        }
        using var _ = await _http.SendAsync(BuildRequest(HttpMethod.Post, "/users/me/e2ee-keys", body));
    }

    public async Task<List<RpcGame>> FetchRpcDirectoryAsync()
    {
        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Get, "/rpc/directory"));
        resp.EnsureSuccessStatusCode();
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.GetProperty("games").Deserialize<List<RpcGame>>() ?? new();
    }

    public async Task<RpcActivity?> SendRpcHeartbeatAsync(
        string? gameId,
        string? executable,
        string details,
        string state,
        long? startedAtMs,
        string source = "desktop_rust")
    {
        var body = new Dictionary<string, object?>
        {
            ["details"] = details,
            ["state"] = state,
            ["source"] = source
        };
        if (!string.IsNullOrEmpty(gameId)) body["gameId"] = gameId;
        if (!string.IsNullOrEmpty(executable)) body["executable"] = executable;
        if (startedAtMs.HasValue) body["startedAt"] = startedAtMs.Value;

        using var resp = await _http.SendAsync(BuildRequest(HttpMethod.Post, "/rpc/heartbeat", body));
        if (!resp.IsSuccessStatusCode) return null;
        using var doc = JsonDocument.Parse(await resp.Content.ReadAsStringAsync());
        return doc.RootElement.TryGetProperty("activity", out var a) ? a.Deserialize<RpcActivity>() : null;
    }

    public async Task ClearRpcHeartbeatAsync()
    {
        try
        {
            using var _ = await _http.SendAsync(BuildRequest(HttpMethod.Delete, "/rpc/heartbeat"));
        }
        catch
        {
            // ignore
        }
    }
}
