using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;
using MeowMSG.WinUI.Models;

namespace MeowMSG.WinUI.Services;

internal sealed class IpcMessage
{
    [JsonPropertyName("token")] public string Token { get; set; } = string.Empty;
    [JsonPropertyName("gameId")] public string? GameId { get; set; }
    [JsonPropertyName("details")] public string Details { get; set; } = string.Empty;
    [JsonPropertyName("state")] public string State { get; set; } = string.Empty;
    [JsonPropertyName("clear")] public bool Clear { get; set; }
}

/// <summary>
/// Ported from desktop/meowmsg-rpc-tray/src/rpc.rs:
/// Scans running Windows processes against /api/rpc/directory, listens for local Game SDK IPC on 127.0.0.1:17459,
/// and sends 15-second heartbeats to /api/rpc/heartbeat.
/// </summary>
public sealed class RpcScanner
{
    private readonly MeowApiClient _api;
    private CancellationTokenSource? _cts;
    private List<RpcGame> _directory = new();
    private DateTimeOffset _lastDirFetch = DateTimeOffset.MinValue;
    private DateTimeOffset _lastHeartbeatSent = DateTimeOffset.MinValue;
    private string? _activeGameId;
    private long? _activeStartedMs;

    private string? _ipcGameId;
    private string _ipcDetails = string.Empty;
    private string _ipcState = string.Empty;
    private DateTimeOffset _ipcUpdatedAt = DateTimeOffset.MinValue;
    private readonly object _ipcLock = new();

    public bool Enabled { get; set; } = true;
    public RpcActivity? CurrentActivity { get; private set; }
    public event Action<RpcActivity?>? ActivityChanged;

    public RpcScanner(MeowApiClient api)
    {
        _api = api;
    }

    public void Start()
    {
        if (_cts != null) return;
        _cts = new CancellationTokenSource();
        var token = _cts.Token;
        string ipcSecret = LoadOrCreateIpcToken();
        _ = RunIpcListenerAsync(ipcSecret, token);
        _ = RunScannerLoopAsync(token);
    }

    public void Stop()
    {
        if (_cts == null) return;
        _cts.Cancel();
        _cts.Dispose();
        _cts = null;
        if (_activeGameId != null)
        {
            _ = _api.ClearRpcHeartbeatAsync();
            _activeGameId = null;
            CurrentActivity = null;
            ActivityChanged?.Invoke(null);
        }
    }

    private static string LoadOrCreateIpcToken()
    {
        string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "MeowMSG");
        string path = Path.Combine(dir, "rpc_ipc_token");
        Directory.CreateDirectory(dir);
        string secret = Convert.ToHexString(RandomNumberGenerator.GetBytes(24)).ToLowerInvariant();
        File.WriteAllText(path, secret);
        return secret;
    }

    private async Task RunIpcListenerAsync(string expectedToken, CancellationToken ct)
    {
        TcpListener? listener = null;
        try
        {
            listener = new TcpListener(IPAddress.Loopback, 17459);
            listener.Start();
            while (!ct.IsCancellationRequested)
            {
                var client = await listener.AcceptTcpClientAsync(ct);
                _ = HandleIpcClientAsync(client, expectedToken, ct);
            }
        }
        catch
        {
            // port may already be bound by standalone tray companion
        }
        finally
        {
            listener?.Stop();
        }
    }

    private async Task HandleIpcClientAsync(TcpClient client, string expectedToken, CancellationToken ct)
    {
        using (client)
        {
            try
            {
                client.ReceiveTimeout = 1000;
                using var stream = client.GetStream();
                using var reader = new StreamReader(stream, Encoding.UTF8);
                string? line = await reader.ReadLineAsync(ct);
                if (string.IsNullOrWhiteSpace(line) || line.Length > 4096) return;

                var msg = JsonSerializer.Deserialize<IpcMessage>(line);
                if (msg == null || msg.Token != expectedToken) return;

                lock (_ipcLock)
                {
                    if (msg.Clear)
                    {
                        _ipcGameId = null;
                        _ipcDetails = string.Empty;
                        _ipcState = string.Empty;
                        _ipcUpdatedAt = DateTimeOffset.MinValue;
                    }
                    else
                    {
                        _ipcGameId = msg.GameId;
                        _ipcDetails = msg.Details;
                        _ipcState = msg.State;
                        _ipcUpdatedAt = DateTimeOffset.UtcNow;
                    }
                }
            }
            catch
            {
                // ignore malformed IPC client
            }
        }
    }

    private async Task RunScannerLoopAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                if (string.IsNullOrEmpty(_api.SessionToken) && string.IsNullOrEmpty(_api.RpcToken))
                {
                    await Task.Delay(2500, ct);
                    continue;
                }

                if ((DateTimeOffset.UtcNow - _lastDirFetch).TotalSeconds >= 300)
                {
                    try
                    {
                        _directory = await _api.FetchRpcDirectoryAsync();
                        _lastDirFetch = DateTimeOffset.UtcNow;
                    }
                    catch
                    {
                        // retry next cycle
                    }
                }

                if (!Enabled)
                {
                    if (_activeGameId != null)
                    {
                        await _api.ClearRpcHeartbeatAsync();
                        _activeGameId = null;
                        _activeStartedMs = null;
                        CurrentActivity = null;
                        ActivityChanged?.Invoke(null);
                    }
                    await Task.Delay(3000, ct);
                    continue;
                }

                (RpcGame Game, string Exe)? matched = ScanRunningProcesses();
                string? ipcGameId = null;
                string ipcDetails = string.Empty;
                string ipcState = string.Empty;
                bool hasIpc = false;

                lock (_ipcLock)
                {
                    if ((DateTimeOffset.UtcNow - _ipcUpdatedAt).TotalSeconds < 60)
                    {
                        hasIpc = true;
                        ipcGameId = _ipcGameId;
                        ipcDetails = _ipcDetails;
                        ipcState = _ipcState;
                    }
                }

                string? chosenId = matched?.Game.Id ?? ipcGameId;
                string? chosenExe = matched?.Exe;
                string source = hasIpc ? "ipc" : "desktop_rust";

                if (!string.IsNullOrEmpty(chosenId))
                {
                    bool changed = _activeGameId != chosenId;
                    if (changed)
                    {
                        _activeGameId = chosenId;
                        _activeStartedMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                    }

                    if (changed || (DateTimeOffset.UtcNow - _lastHeartbeatSent).TotalSeconds >= 15)
                    {
                        var act = await _api.SendRpcHeartbeatAsync(
                            chosenId,
                            chosenExe,
                            ipcDetails,
                            ipcState,
                            _activeStartedMs,
                            source);
                        if (act != null)
                        {
                            _lastHeartbeatSent = DateTimeOffset.UtcNow;
                            CurrentActivity = act;
                            ActivityChanged?.Invoke(act);
                        }
                    }
                }
                else if (_activeGameId != null)
                {
                    await _api.ClearRpcHeartbeatAsync();
                    _activeGameId = null;
                    _activeStartedMs = null;
                    _lastHeartbeatSent = DateTimeOffset.MinValue;
                    CurrentActivity = null;
                    ActivityChanged?.Invoke(null);
                }

                await Task.Delay(5000, ct);
            }
            catch (OperationCanceledException)
            {
                break;
            }
            catch
            {
                await Task.Delay(5000, ct);
            }
        }
    }

    private (RpcGame Game, string Exe)? ScanRunningProcesses()
    {
        if (_directory.Count == 0) return null;
        var running = Process.GetProcesses()
            .Select(p =>
            {
                try { return (p.ProcessName + ".exe").ToLowerInvariant(); }
                catch { return string.Empty; }
                finally { p.Dispose(); }
            })
            .Where(name => !string.IsNullOrEmpty(name))
            .ToHashSet();

        foreach (var game in _directory)
        {
            foreach (var exe in game.Executables)
            {
                string norm = exe.Trim().ToLowerInvariant();
                if (running.Contains(norm) || running.Contains(norm + ".exe"))
                {
                    return (game, norm);
                }
            }
        }
        return null;
    }
}
