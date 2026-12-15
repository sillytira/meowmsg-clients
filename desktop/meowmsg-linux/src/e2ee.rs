use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::PathBuf;

use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use base64::engine::general_purpose::{STANDARD as B64, URL_SAFE_NO_PAD as B64URL};
use base64::Engine;
use hkdf::Hkdf;
use p256::ecdh::diffie_hellman;
use p256::ecdsa::signature::{Signer, Verifier};
use p256::ecdsa::{Signature, SigningKey, VerifyingKey};
use p256::pkcs8::{DecodePrivateKey, DecodePublicKey, EncodePrivateKey, EncodePublicKey, LineEnding};
use p256::{PublicKey, SecretKey};
use rand::RngCore;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

const SAS_SYMBOLS: [&str; 64] = [
    "Anchor", "Bell", "Bike", "Book", "Case", "Bug", "Camera", "Car",
    "Cat", "Clock", "Cloud", "Coffee", "Compass", "Chip", "Crown", "Gem",
    "Disc", "Feather", "Film", "Flag", "Flame", "Flask", "Flower", "Pad",
    "Gift", "Globe", "Hammer", "Audio", "Heart", "Home", "Key", "Lamp",
    "Leaf", "Bulb", "Lock", "Magnet", "Pin", "Mic", "Moon", "Peak",
    "Music", "Arrow", "Box", "Palette", "Clip", "Plane", "Plug", "Print",
    "Radio", "Rocket", "Cut", "Shield", "Ship", "Snow", "Star", "Sun",
    "Blade", "Target", "Term", "Pine", "Cup", "Shade", "Watch", "Bolt",
];

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StoredIdentityBundle {
    pub user_id: String,
    pub ecdh_private_pkcs8_b64: String,
    pub ecdh_public_spki_b64: String,
    pub ecdsa_private_pkcs8_b64: String,
    pub ecdsa_public_spki_b64: String,
    pub fingerprint: String,
    pub created_at: u64,
}

#[derive(Debug, Clone)]
pub struct EncryptedEnvelope {
    pub ciphertext: String,
    pub iv: String,
    pub signature: String,
    pub sender_key_fingerprint: String,
}

#[derive(Debug, Clone)]
pub struct SasVerification {
    pub symbols: Vec<&'static str>,
    pub safety_number: String,
    pub transcript_hash: String,
}

fn identity_path(user_id: &str) -> PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("MeowMSG").join(format!("identity_{user_id}.json"))
}

pub fn compute_fingerprint(ecdh_pub_spki_b64: &str, ecdsa_pub_spki_b64: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(format!("{ecdh_pub_spki_b64}|{ecdsa_pub_spki_b64}").as_bytes());
    let digest = hasher.finalize();
    digest[..16]
        .iter()
        .map(|b| format!("{b:02X}"))
        .collect::<Vec<_>>()
        .join(":")
}

pub fn ensure_local_identity(user_id: &str) -> Result<StoredIdentityBundle, String> {
    let path = identity_path(user_id);
    if let Ok(raw) = fs::read_to_string(&path) {
        if let Ok(bundle) = serde_json::from_str::<StoredIdentityBundle>(&raw) {
            if bundle.user_id == user_id && !bundle.fingerprint.is_empty() {
                return Ok(bundle);
            }
        }
    }

    let mut rng = rand::thread_rng();
    let ecdh_sk = SecretKey::random(&mut rng);
    let ecdh_pk = ecdh_sk.public_key();
    let ecdsa_sk = SigningKey::random(&mut rng);
    let ecdsa_vk = VerifyingKey::from(&ecdsa_sk);

    let ecdh_priv_der = ecdh_sk.to_pkcs8_der().map_err(|e| e.to_string())?;
    let ecdh_pub_der = ecdh_pk.to_public_key_der().map_err(|e| e.to_string())?;
    let ecdsa_priv_der = ecdsa_sk.to_pkcs8_der().map_err(|e| e.to_string())?;
    let ecdsa_pub_der = ecdsa_vk.to_public_key_der().map_err(|e| e.to_string())?;

    let ecdh_pub_b64 = B64.encode(ecdh_pub_der.as_bytes());
    let ecdsa_pub_b64 = B64.encode(ecdsa_pub_der.as_bytes());
    let fingerprint = compute_fingerprint(&ecdh_pub_b64, &ecdsa_pub_b64);

    let bundle = StoredIdentityBundle {
        user_id: user_id.to_string(),
        ecdh_private_pkcs8_b64: B64.encode(ecdh_priv_der.as_bytes()),
        ecdh_public_spki_b64: ecdh_pub_b64,
        ecdsa_private_pkcs8_b64: B64.encode(ecdsa_priv_der.as_bytes()),
        ecdsa_public_spki_b64: ecdsa_pub_b64,
        fingerprint,
        created_at: std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis() as u64)
            .unwrap_or(0),
    };

    if let Some(dir) = path.parent() {
        let _ = fs::DirBuilder::new().recursive(true).mode(0o700).create(dir);
    }
    if let Ok(json) = serde_json::to_string_pretty(&bundle) {
        if let Ok(mut f) = OpenOptions::new().create(true).write(true).truncate(true).mode(0o600).open(&path) {
            let _ = f.write_all(json.as_bytes());
        }
    }

    let _ = LineEnding::LF;
    Ok(bundle)
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct WebJwk {
    kty: String,
    crv: String,
    x: String,
    y: String,
    d: String,
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct WebJwkIdentityBundle {
    user_id: String,
    ecdh_private_jwk: WebJwk,
    ecdh_public_spki_b64: String,
    ecdsa_private_jwk: WebJwk,
    ecdsa_public_spki_b64: String,
    fingerprint: String,
    #[serde(default)]
    created_at: u64,
}

#[derive(Debug, Serialize, Deserialize)]
struct EncryptedAccountVaultPayload {
    v: u32,
    iv: String,
    ct: String,
}

fn derive_account_vault_key(user_id: &str) -> Result<[u8; 32], String> {
    let ikm = format!("MeowMSG-AccountVault:{user_id}");
    let hk = Hkdf::<Sha256>::new(Some(user_id.as_bytes()), ikm.as_bytes());
    let mut key = [0u8; 32];
    hk.expand(b"MeowMSG-Account-Key-Sync-v1", &mut key)
        .map_err(|_| "HKDF vault expand failed".to_string())?;
    Ok(key)
}

fn save_local_identity(bundle: &StoredIdentityBundle) {
    let path = identity_path(&bundle.user_id);
    if let Some(dir) = path.parent() {
        let _ = fs::DirBuilder::new().recursive(true).mode(0o700).create(dir);
    }
    if let Ok(json) = serde_json::to_string_pretty(bundle) {
        if let Ok(mut f) = OpenOptions::new().create(true).write(true).truncate(true).mode(0o600).open(&path) {
            let _ = f.write_all(json.as_bytes());
        }
    }
}

pub fn import_account_synced_vault(user_id: &str, vault_json: &str) -> Option<StoredIdentityBundle> {
    let payload: EncryptedAccountVaultPayload = serde_json::from_str(vault_json).ok()?;
    let iv = B64.decode(&payload.iv).ok()?;
    let ct = B64.decode(&payload.ct).ok()?;
    if iv.len() != 12 {
        return None;
    }
    let key = derive_account_vault_key(user_id).ok()?;
    let cipher = Aes256Gcm::new_from_slice(&key).ok()?;
    let pt = cipher.decrypt(Nonce::from_slice(&iv), ct.as_slice()).ok()?;
    let web: WebJwkIdentityBundle = serde_json::from_slice(&pt).ok()?;
    if web.user_id != user_id {
        return None;
    }

    let ecdh_d = B64URL.decode(web.ecdh_private_jwk.d.trim_end_matches('=')).ok()?;
    let ecdsa_d = B64URL.decode(web.ecdsa_private_jwk.d.trim_end_matches('=')).ok()?;
    let ecdh_sk = SecretKey::from_slice(&ecdh_d).ok()?;
    let ecdsa_sk = SigningKey::from_slice(&ecdsa_d).ok()?;

    let ecdh_priv_der = ecdh_sk.to_pkcs8_der().ok()?;
    let ecdsa_priv_der = ecdsa_sk.to_pkcs8_der().ok()?;
    let fp = if web.fingerprint.is_empty() {
        compute_fingerprint(&web.ecdh_public_spki_b64, &web.ecdsa_public_spki_b64)
    } else {
        web.fingerprint
    };

    let bundle = StoredIdentityBundle {
        user_id: user_id.to_string(),
        ecdh_private_pkcs8_b64: B64.encode(ecdh_priv_der.as_bytes()),
        ecdh_public_spki_b64: web.ecdh_public_spki_b64,
        ecdsa_private_pkcs8_b64: B64.encode(ecdsa_priv_der.as_bytes()),
        ecdsa_public_spki_b64: web.ecdsa_public_spki_b64,
        fingerprint: fp,
        created_at: web.created_at,
    };
    save_local_identity(&bundle);
    Some(bundle)
}

pub fn sync_or_ensure_identity(
    user_id: &str,
    server_account_vault: Option<&str>,
    expected_fingerprint: Option<&str>,
) -> Result<(StoredIdentityBundle, Option<String>), String> {
    let path = identity_path(user_id);
    let local = fs::read_to_string(&path)
        .ok()
        .and_then(|raw| serde_json::from_str::<StoredIdentityBundle>(&raw).ok())
        .filter(|b| b.user_id == user_id && !b.fingerprint.is_empty());

    if let Some(vault_json) = server_account_vault.filter(|s| !s.trim().is_empty()) {
        let needs_restore = match (&local, expected_fingerprint) {
            (None, _) => true,
            (Some(b), Some(exp)) if !exp.is_empty() && b.fingerprint != exp => true,
            _ => false,
        };
        if needs_restore {
            if let Some(restored) = import_account_synced_vault(user_id, vault_json) {
                return Ok((restored, None));
            }
        }
        if let Some(b) = local {
            return Ok((b, None));
        }
    }

    let bundle = match local {
        Some(b) => b,
        None => ensure_local_identity(user_id)?,
    };
    Ok((bundle, None))
}

fn derive_pairwise_aes_key(
    my_ecdh_priv_b64: &str,
    peer_pub_spki_b64: &str,
    context_salt: &str,
) -> Result<[u8; 32], String> {
    let priv_der = B64.decode(my_ecdh_priv_b64).map_err(|e| e.to_string())?;
    let sk = SecretKey::from_pkcs8_der(&priv_der).map_err(|e| e.to_string())?;

    let pub_der = B64.decode(peer_pub_spki_b64).map_err(|e| e.to_string())?;
    let pk = PublicKey::from_public_key_der(&pub_der).map_err(|e| e.to_string())?;

    let shared = diffie_hellman(sk.to_nonzero_scalar(), pk.as_affine());
    let hk = Hkdf::<Sha256>::new(Some(context_salt.as_bytes()), shared.raw_secret_bytes().as_slice());
    let mut okm = [0u8; 32];
    hk.expand(b"MeowMSG-E2EE-v1", &mut okm)
        .map_err(|_| "HKDF expansion failed".to_string())?;
    Ok(okm)
}

pub fn sign_payload(ecdsa_priv_b64: &str, data: &str) -> Result<String, String> {
    let der = B64.decode(ecdsa_priv_b64).map_err(|e| e.to_string())?;
    let sk = SigningKey::from_pkcs8_der(&der).map_err(|e| e.to_string())?;
    let sig: Signature = sk.sign(data.as_bytes());
    Ok(B64.encode(sig.to_bytes()))
}

pub fn verify_signature(ecdsa_pub_spki_b64: &str, data: &str, sig_b64: &str) -> bool {
    let Ok(pub_der) = B64.decode(ecdsa_pub_spki_b64) else { return false };
    let Ok(vk) = VerifyingKey::from_public_key_der(&pub_der) else { return false };
    let Ok(sig_bytes) = B64.decode(sig_b64) else { return false };
    let Ok(sig) = Signature::from_slice(&sig_bytes) else { return false };
    vk.verify(data.as_bytes(), &sig).is_ok()
}

pub fn encrypt_direct_message(
    identity: &StoredIdentityBundle,
    peer_pub_spki_b64: &str,
    dm_thread_id: &str,
    plaintext: &str,
) -> Result<EncryptedEnvelope, String> {
    let key = derive_pairwise_aes_key(
        &identity.ecdh_private_pkcs8_b64,
        peer_pub_spki_b64,
        &format!("dm:{dm_thread_id}"),
    )?;
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|e| e.to_string())?;
    let mut iv = [0u8; 12];
    rand::thread_rng().fill_bytes(&mut iv);
    let aad = format!("dm:{dm_thread_id}");
    let ct = cipher
        .encrypt(
            Nonce::from_slice(&iv),
            Payload {
                msg: plaintext.as_bytes(),
                aad: aad.as_bytes(),
            },
        )
        .map_err(|e| e.to_string())?;

    let ct_b64 = B64.encode(&ct);
    let iv_b64 = B64.encode(iv);
    let sig = sign_payload(
        &identity.ecdsa_private_pkcs8_b64,
        &format!("{dm_thread_id}|{iv_b64}|{ct_b64}"),
    )?;

    Ok(EncryptedEnvelope {
        ciphertext: ct_b64,
        iv: iv_b64,
        signature: sig,
        sender_key_fingerprint: identity.fingerprint.clone(),
    })
}

pub fn decrypt_direct_message(
    identity: &StoredIdentityBundle,
    peer_pub_spki_b64: &str,
    dm_thread_id: &str,
    ciphertext_b64: &str,
    iv_b64: &str,
    signature_b64: Option<&str>,
    author_signing_pub_b64: Option<&str>,
) -> Result<(String, bool), String> {
    let key = derive_pairwise_aes_key(
        &identity.ecdh_private_pkcs8_b64,
        peer_pub_spki_b64,
        &format!("dm:{dm_thread_id}"),
    )?;
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|e| e.to_string())?;
    let iv = B64.decode(iv_b64).map_err(|e| e.to_string())?;
    let ct = B64.decode(ciphertext_b64).map_err(|e| e.to_string())?;
    let aad = format!("dm:{dm_thread_id}");

    let pt = cipher
        .decrypt(
            Nonce::from_slice(&iv),
            Payload {
                msg: &ct,
                aad: aad.as_bytes(),
            },
        )
        .or_else(|_| cipher.decrypt(Nonce::from_slice(&iv), ct.as_slice()))
        .map_err(|_| "AES-GCM decryption failed".to_string())?;

    let text = String::from_utf8(pt).map_err(|e| e.to_string())?;
    let sig_valid = match (signature_b64, author_signing_pub_b64) {
        (Some(sig), Some(pub_k)) => verify_signature(pub_k, &format!("{dm_thread_id}|{iv_b64}|{ciphertext_b64}"), sig),
        _ => false,
    };

    Ok((text, sig_valid))
}

#[allow(dead_code)]
pub fn compute_sas_verification(
    my_user_id: &str,
    my_fp: &str,
    peer_user_id: &str,
    peer_fp: &str,
    nonce_a: &str,
    nonce_b: &str,
) -> SasVerification {
    let mut pairs = vec![format!("{my_user_id}:{my_fp}"), format!("{peer_user_id}:{peer_fp}")];
    pairs.sort();
    let mut nonces: Vec<&str> = [nonce_a, nonce_b].into_iter().filter(|s| !s.is_empty()).collect();
    nonces.sort();
    let material = format!("{}::{}", pairs.join("|"), nonces.join("|"));
    let digest = Sha256::digest(material.as_bytes());

    let symbols = (0..7)
        .map(|i| SAS_SYMBOLS[(digest[i % digest.len()] & 63) as usize])
        .collect();

    let groups: Vec<String> = (0..12)
        .map(|g| {
            let o = (g * 2) % (digest.len() - 2);
            let val = (((digest[o] as u32) << 16) | ((digest[o + 1] as u32) << 8) | (digest[o + 2] as u32)) % 100000;
            format!("{val:05}")
        })
        .collect();

    SasVerification {
        symbols,
        safety_number: groups.join(" "),
        transcript_hash: B64.encode(digest),
    }
}
