using System;
using System.Collections.Generic;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using MeowMSG.WinUI.Services;

namespace MeowMSG.WinUI.Crypto;

public sealed class StoredIdentityBundle
{
    [JsonPropertyName("userId")] public string UserId { get; set; } = string.Empty;
    [JsonPropertyName("ecdhPrivatePkcs8B64")] public string EcdhPrivatePkcs8B64 { get; set; } = string.Empty;
    [JsonPropertyName("ecdhPublicSpkiB64")] public string EcdhPublicSpkiB64 { get; set; } = string.Empty;
    [JsonPropertyName("ecdsaPrivatePkcs8B64")] public string EcdsaPrivatePkcs8B64 { get; set; } = string.Empty;
    [JsonPropertyName("ecdsaPublicSpkiB64")] public string EcdsaPublicSpkiB64 { get; set; } = string.Empty;
    [JsonPropertyName("fingerprint")] public string Fingerprint { get; set; } = string.Empty;
    [JsonPropertyName("createdAt")] public long CreatedAt { get; set; }
}

public sealed record EncryptedEnvelope(
    string Ciphertext,
    string Iv,
    string Signature,
    string SenderKeyFingerprint);

public sealed record SasVerificationResult(
    IReadOnlyList<string> Symbols,
    string SafetyNumber,
    string TranscriptHash);

/// <summary>
/// Wire-compatible MeowMSG E2EE engine (ECDH P-256 + ECDSA P-256 + HKDF-SHA256 + AES-256-GCM + SAS).
/// </summary>
public static class MeowE2EE
{
    private static readonly string[] SasSymbols =
    {
        "Anchor","Bell","Bike","Book","Case","Bug","Camera","Car",
        "Cat","Clock","Cloud","Coffee","Compass","Chip","Crown","Gem",
        "Disc","Feather","Film","Flag","Flame","Flask","Flower","Pad",
        "Gift","Globe","Hammer","Audio","Heart","Home","Key","Lamp",
        "Leaf","Bulb","Lock","Magnet","Pin","Mic","Moon","Peak",
        "Music","Arrow","Box","Palette","Clip","Plane","Plug","Print",
        "Radio","Rocket","Cut","Shield","Ship","Snow","Star","Sun",
        "Blade","Target","Term","Pine","Cup","Shade","Watch","Bolt"
    };

    public static string ComputeFingerprint(string ecdhPublicSpkiB64, string ecdsaPublicSpkiB64)
    {
        byte[] data = Encoding.UTF8.GetBytes($"{ecdhPublicSpkiB64}|{ecdsaPublicSpkiB64}");
        byte[] digest = SHA256.HashData(data);
        return string.Join(":", digest.Take(16).Select(b => b.ToString("X2")));
    }

    public static StoredIdentityBundle EnsureLocalIdentity(string userId)
    {
        var vault = CredentialVault.Load();
        if (!string.IsNullOrWhiteSpace(vault.E2eeIdentityJson))
        {
            try
            {
                var existing = JsonSerializer.Deserialize<StoredIdentityBundle>(vault.E2eeIdentityJson);
                if (existing != null && existing.UserId == userId && !string.IsNullOrEmpty(existing.Fingerprint))
                {
                    return existing;
                }
            }
            catch
            {
                // regenerate if corrupted
            }
        }

        using var ecdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
        using var ecdsa = ECDsa.Create(ECCurve.NamedCurves.nistP256);

        string ecdhPub = Convert.ToBase64String(ecdh.ExportSubjectPublicKeyInfo());
        string ecdsaPub = Convert.ToBase64String(ecdsa.ExportSubjectPublicKeyInfo());
        var bundle = new StoredIdentityBundle
        {
            UserId = userId,
            EcdhPrivatePkcs8B64 = Convert.ToBase64String(ecdh.ExportPkcs8PrivateKey()),
            EcdhPublicSpkiB64 = ecdhPub,
            EcdsaPrivatePkcs8B64 = Convert.ToBase64String(ecdsa.ExportPkcs8PrivateKey()),
            EcdsaPublicSpkiB64 = ecdsaPub,
            Fingerprint = ComputeFingerprint(ecdhPub, ecdsaPub),
            CreatedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()
        };

        vault.UserId = userId;
        vault.E2eeIdentityJson = JsonSerializer.Serialize(bundle);
        CredentialVault.Save(vault);
        return bundle;
    }

    public static byte[] DerivePairwiseAesKey(string myEcdhPrivatePkcs8B64, string peerPublicSpkiB64, string contextSalt)
    {
        using var myPriv = ECDiffieHellman.Create();
        myPriv.ImportPkcs8PrivateKey(Convert.FromBase64String(myEcdhPrivatePkcs8B64), out _);

        using var peerPub = ECDiffieHellman.Create();
        peerPub.ImportSubjectPublicKeyInfo(Convert.FromBase64String(peerPublicSpkiB64), out _);

        byte[] sharedSecret = myPriv.DeriveRawSecretAgreement(peerPub.PublicKey);
        return HKDF.DeriveKey(
            HashAlgorithmName.SHA256,
            sharedSecret,
            32,
            Encoding.UTF8.GetBytes(contextSalt),
            Encoding.UTF8.GetBytes("MeowMSG-E2EE-v1"));
    }

    public static string SignPayload(string ecdsaPrivatePkcs8B64, string data)
    {
        using var ecdsa = ECDsa.Create();
        ecdsa.ImportPkcs8PrivateKey(Convert.FromBase64String(ecdsaPrivatePkcs8B64), out _);
        byte[] sig = ecdsa.SignData(
            Encoding.UTF8.GetBytes(data),
            HashAlgorithmName.SHA256,
            DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        return Convert.ToBase64String(sig);
    }

    public static bool VerifySignature(string ecdsaPublicSpkiB64, string data, string signatureB64)
    {
        try
        {
            using var ecdsa = ECDsa.Create();
            ecdsa.ImportSubjectPublicKeyInfo(Convert.FromBase64String(ecdsaPublicSpkiB64), out _);
            return ecdsa.VerifyData(
                Encoding.UTF8.GetBytes(data),
                Convert.FromBase64String(signatureB64),
                HashAlgorithmName.SHA256,
                DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        }
        catch
        {
            return false;
        }
    }

    public static EncryptedEnvelope EncryptDirectMessage(
        StoredIdentityBundle myIdentity,
        string peerPublicSpkiB64,
        string dmThreadId,
        string plaintext)
    {
        byte[] aesKey = DerivePairwiseAesKey(myIdentity.EcdhPrivatePkcs8B64, peerPublicSpkiB64, $"dm:{dmThreadId}");
        byte[] iv = RandomNumberGenerator.GetBytes(12);
        byte[] pt = Encoding.UTF8.GetBytes(plaintext);
        byte[] aad = Encoding.UTF8.GetBytes($"dm:{dmThreadId}");
        byte[] ct = new byte[pt.Length];
        byte[] tag = new byte[16];

        using (var gcm = new AesGcm(aesKey, 16))
        {
            gcm.Encrypt(iv, pt, ct, tag, aad);
        }

        byte[] combined = new byte[ct.Length + tag.Length];
        Buffer.BlockCopy(ct, 0, combined, 0, ct.Length);
        Buffer.BlockCopy(tag, 0, combined, ct.Length, tag.Length);

        string ctB64 = Convert.ToBase64String(combined);
        string ivB64 = Convert.ToBase64String(iv);
        string sig = SignPayload(myIdentity.EcdsaPrivatePkcs8B64, $"{dmThreadId}|{ivB64}|{ctB64}");
        return new EncryptedEnvelope(ctB64, ivB64, sig, myIdentity.Fingerprint);
    }

    public static (string Plaintext, bool SignatureValid) DecryptDirectMessage(
        StoredIdentityBundle myIdentity,
        string peerPublicSpkiB64,
        string dmThreadId,
        string ciphertextB64,
        string ivB64,
        string? signatureB64,
        string? authorSigningPubKey)
    {
        byte[] aesKey = DerivePairwiseAesKey(myIdentity.EcdhPrivatePkcs8B64, peerPublicSpkiB64, $"dm:{dmThreadId}");
        byte[] iv = Convert.FromBase64String(ivB64);
        byte[] combined = Convert.FromBase64String(ciphertextB64);
        if (combined.Length < 16) throw new CryptographicException("Invalid AES-GCM payload");

        byte[] ct = new byte[combined.Length - 16];
        byte[] tag = new byte[16];
        Buffer.BlockCopy(combined, 0, ct, 0, ct.Length);
        Buffer.BlockCopy(combined, ct.Length, tag, 0, 16);

        byte[] pt = new byte[ct.Length];
        byte[] aad = Encoding.UTF8.GetBytes($"dm:{dmThreadId}");

        using (var gcm = new AesGcm(aesKey, 16))
        {
            try
            {
                gcm.Decrypt(iv, ct, tag, pt, aad);
            }
            catch (CryptographicException)
            {
                gcm.Decrypt(iv, ct, tag, pt);
            }
        }

        bool sigValid = false;
        if (!string.IsNullOrEmpty(signatureB64) && !string.IsNullOrEmpty(authorSigningPubKey))
        {
            sigValid = VerifySignature(authorSigningPubKey, $"{dmThreadId}|{ivB64}|{ciphertextB64}", signatureB64);
        }

        return (Encoding.UTF8.GetString(pt), sigValid);
    }

    public static SasVerificationResult ComputeSasVerification(
        string myUserId,
        string myFingerprint,
        string peerUserId,
        string peerFingerprint,
        string nonceA = "",
        string nonceB = "")
    {
        var pairs = new[] { $"{myUserId}:{myFingerprint}", $"{peerUserId}:{peerFingerprint}" }
            .OrderBy(s => s, StringComparer.Ordinal)
            .ToArray();
        var nonces = new[] { nonceA, nonceB }
            .Where(s => !string.IsNullOrEmpty(s))
            .OrderBy(s => s, StringComparer.Ordinal)
            .ToArray();

        string material = $"{string.Join("|", pairs)}::{string.Join("|", nonces)}";
        byte[] digest = SHA256.HashData(Encoding.UTF8.GetBytes(material));

        var symbols = new List<string>(7);
        for (int i = 0; i < 7; i++)
        {
            byte b = digest[i % digest.Length];
            symbols.Add(SasSymbols[b & 63]);
        }

        var groups = new List<string>(12);
        for (int g = 0; g < 12; g++)
        {
            int o = (g * 2) % (digest.Length - 2);
            int val = ((digest[o] << 16) | (digest[o + 1] << 8) | digest[o + 2]) % 100000;
            groups.Add(val.ToString("D5"));
        }

        return new SasVerificationResult(symbols, string.Join(" ", groups), Convert.ToBase64String(digest));
    }
}
