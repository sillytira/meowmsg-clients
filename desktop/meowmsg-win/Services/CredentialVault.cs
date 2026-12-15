using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace MeowMSG.WinUI.Services;

public sealed class VaultSecrets
{
    public string? SessionToken { get; set; }
    public string? RpcToken { get; set; }
    public string? UserId { get; set; }
    public string? E2eeIdentityJson { get; set; }
    public bool AutoRpcEnabled { get; set; } = true;
}

/// <summary>
/// Persists MeowMSG session tokens, RPC tokens, and E2EE private keys encrypted with Windows DPAPI (CryptProtectData).
/// </summary>
public static class CredentialVault
{
    private static readonly string VaultDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "MeowMSG");
    private static readonly string VaultPath = Path.Combine(VaultDir, "vault.dpapi");

    [StructLayout(LayoutKind.Sequential)]
    private struct DATA_BLOB
    {
        public int cbData;
        public nint pbData;
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptProtectData(
        ref DATA_BLOB pDataIn,
        string? szDataDescr,
        nint pOptionalEntropy,
        nint pvReserved,
        nint pPromptStruct,
        int dwFlags,
        out DATA_BLOB pDataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptUnprotectData(
        ref DATA_BLOB pDataIn,
        out nint ppszDataDescr,
        nint pOptionalEntropy,
        nint pvReserved,
        nint pPromptStruct,
        int dwFlags,
        out DATA_BLOB pDataOut);

    [DllImport("kernel32.dll")]
    private static extern nint LocalFree(nint hMem);

    public static VaultSecrets Load()
    {
        try
        {
            if (!File.Exists(VaultPath)) return new VaultSecrets();
            byte[] cipher = File.ReadAllBytes(VaultPath);
            byte[] plain = UnprotectBytes(cipher);
            return JsonSerializer.Deserialize<VaultSecrets>(Encoding.UTF8.GetString(plain)) ?? new VaultSecrets();
        }
        catch
        {
            return new VaultSecrets();
        }
    }

    public static void Save(VaultSecrets secrets)
    {
        try
        {
            Directory.CreateDirectory(VaultDir);
            byte[] plain = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(secrets));
            byte[] cipher = ProtectBytes(plain);
            File.WriteAllBytes(VaultPath, cipher);
        }
        catch
        {
            // ignore disk failure
        }
    }

    public static void ClearSession()
    {
        var current = Load();
        current.SessionToken = null;
        current.RpcToken = null;
        Save(current);
    }

    private static byte[] ProtectBytes(byte[] plain)
    {
        DATA_BLOB inBlob = new()
        {
            cbData = plain.Length,
            pbData = Marshal.AllocHGlobal(plain.Length)
        };
        try
        {
            Marshal.Copy(plain, 0, inBlob.pbData, plain.Length);
            if (!CryptProtectData(ref inBlob, "MeowMSG Vault", 0, 0, 0, 0x01, out var outBlob))
            {
                throw new InvalidOperationException($"CryptProtectData failed: {Marshal.GetLastWin32Error()}");
            }
            try
            {
                byte[] result = new byte[outBlob.cbData];
                Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
                return result;
            }
            finally
            {
                if (outBlob.pbData != 0) LocalFree(outBlob.pbData);
            }
        }
        finally
        {
            Marshal.FreeHGlobal(inBlob.pbData);
        }
    }

    private static byte[] UnprotectBytes(byte[] cipher)
    {
        DATA_BLOB inBlob = new()
        {
            cbData = cipher.Length,
            pbData = Marshal.AllocHGlobal(cipher.Length)
        };
        try
        {
            Marshal.Copy(cipher, 0, inBlob.pbData, cipher.Length);
            if (!CryptUnprotectData(ref inBlob, out nint desc, 0, 0, 0, 0x01, out var outBlob))
            {
                throw new InvalidOperationException($"CryptUnprotectData failed: {Marshal.GetLastWin32Error()}");
            }
            if (desc != 0) LocalFree(desc);
            try
            {
                byte[] result = new byte[outBlob.cbData];
                Marshal.Copy(outBlob.pbData, result, 0, outBlob.cbData);
                return result;
            }
            finally
            {
                if (outBlob.pbData != 0) LocalFree(outBlob.pbData);
            }
        }
        finally
        {
            Marshal.FreeHGlobal(inBlob.pbData);
        }
    }
}
