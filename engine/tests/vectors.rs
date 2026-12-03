//! Tests of the Rust API: known answers from two independent tools, round
//! trips, and every way a wrong key or a changed byte must be refused.

mod common;

use common::{hex, AES_VECTORS, ARGON_VECTORS};
use keymaster_engine::cipher::{self, NONCE_LEN, OVERHEAD};
use keymaster_engine::{kdf, random, EngineError};

fn key() -> Vec<u8> {
    (0u8..32).collect()
}

// ---------------------------------------------------------------
// AES-256-GCM
// ---------------------------------------------------------------

#[test]
fn aes_seal_gives_the_reference_bytes() {
    for v in AES_VECTORS {
        let sealed = hex(v.sealed);
        let mut nonce = [0u8; NONCE_LEN];
        nonce.copy_from_slice(&sealed[..NONCE_LEN]);
        let made = cipher::seal_with_nonce(&hex(v.key), &nonce, &hex(v.aad), &hex(v.plain))
            .unwrap_or_else(|e| panic!("{}: {e}", v.name));
        assert_eq!(made, sealed, "{}", v.name);
    }
}

#[test]
fn aes_open_reads_the_reference_bytes() {
    for v in AES_VECTORS {
        let plain = cipher::open(&hex(v.key), &hex(v.aad), &hex(v.sealed))
            .unwrap_or_else(|e| panic!("{}: {e}", v.name));
        assert_eq!(plain.as_slice(), hex(v.plain).as_slice(), "{}", v.name);
    }
}

#[test]
fn aes_round_trip_for_many_sizes() {
    let key = key();
    for size in [0usize, 1, 15, 16, 17, 31, 32, 33, 1000, 65_536, 1_000_000] {
        let plain: Vec<u8> = (0..size).map(|i| (i % 253) as u8).collect();
        let sealed = cipher::seal(&key, b"aad", &plain).unwrap();
        assert_eq!(sealed.len(), size + OVERHEAD, "size {size}");
        let back = cipher::open(&key, b"aad", &sealed).unwrap();
        assert_eq!(back.as_slice(), plain.as_slice(), "size {size}");
    }
}

#[test]
fn aes_every_seal_uses_a_new_nonce() {
    let key = key();
    let a = cipher::seal(&key, b"", b"same message").unwrap();
    let b = cipher::seal(&key, b"", b"same message").unwrap();
    assert_ne!(a, b);
    assert_ne!(&a[..NONCE_LEN], &b[..NONCE_LEN]);
}

#[test]
fn aes_any_changed_byte_is_refused() {
    let key = key();
    let sealed =
        cipher::seal(&key, b"keymaster:v1:test", b"a message that is long enough").unwrap();
    for i in 0..sealed.len() {
        let mut bad = sealed.clone();
        bad[i] ^= 0x01;
        assert_eq!(
            cipher::open(&key, b"keymaster:v1:test", &bad).unwrap_err(),
            EngineError::AuthenticationFailed,
            "changed byte {i}"
        );
    }
}

#[test]
fn aes_wrong_key_or_aad_is_refused() {
    let key = key();
    let sealed = cipher::seal(&key, b"purpose-a", b"secret").unwrap();
    let mut other = key.clone();
    other[0] ^= 1;
    assert_eq!(
        cipher::open(&other, b"purpose-a", &sealed).unwrap_err(),
        EngineError::AuthenticationFailed
    );
    assert_eq!(
        cipher::open(&key, b"purpose-b", &sealed).unwrap_err(),
        EngineError::AuthenticationFailed
    );
    assert_eq!(
        cipher::open(&key, b"", &sealed).unwrap_err(),
        EngineError::AuthenticationFailed
    );
}

#[test]
fn aes_cut_or_extended_data_is_refused() {
    let key = key();
    let sealed = cipher::seal(&key, b"", b"secret").unwrap();

    let mut longer = sealed.clone();
    longer.push(0);
    assert_eq!(
        cipher::open(&key, b"", &longer).unwrap_err(),
        EngineError::AuthenticationFailed
    );

    let shorter = &sealed[..sealed.len() - 1];
    assert_eq!(
        cipher::open(&key, b"", shorter).unwrap_err(),
        EngineError::AuthenticationFailed
    );

    for len in 0..OVERHEAD {
        assert_eq!(
            cipher::open(&key, b"", &sealed[..len]).unwrap_err(),
            EngineError::InputTooShort,
            "length {len}"
        );
    }
}

#[test]
fn aes_key_must_be_32_bytes() {
    for len in [0usize, 16, 24, 31, 33, 64] {
        let key = vec![7u8; len];
        assert_eq!(
            cipher::seal(&key, b"", b"x").unwrap_err(),
            EngineError::BadKeyLength,
            "seal, key length {len}"
        );
        let sealed = vec![0u8; OVERHEAD + 1];
        assert_eq!(
            cipher::open(&key, b"", &sealed).unwrap_err(),
            EngineError::BadKeyLength,
            "open, key length {len}"
        );
    }
}

// ---------------------------------------------------------------
// Argon2id
// ---------------------------------------------------------------

#[test]
fn argon2id_gives_the_reference_bytes() {
    for v in ARGON_VECTORS {
        let mut out = vec![0u8; v.length];
        kdf::argon2id(
            &hex(v.password),
            &hex(v.salt),
            v.memory,
            v.iterations,
            v.lanes,
            &mut out,
        )
        .unwrap_or_else(|e| panic!("{}: {e}", v.name));
        assert_eq!(out, hex(v.hash), "{}", v.name);
    }
}

#[test]
fn argon2id_same_input_same_key_other_pin_other_key() {
    let salt = [9u8; 16];
    let mut a = [0u8; 32];
    let mut b = [0u8; 32];
    let mut c = [0u8; 32];
    kdf::argon2id(b"123456", &salt, 64, 1, 1, &mut a).unwrap();
    kdf::argon2id(b"123456", &salt, 64, 1, 1, &mut b).unwrap();
    kdf::argon2id(b"123457", &salt, 64, 1, 1, &mut c).unwrap();
    assert_eq!(a, b);
    assert_ne!(a, c);
}

#[test]
fn argon2id_refuses_numbers_outside_the_limits() {
    let salt = [1u8; 16];
    let mut out = [0u8; 32];
    let bad = EngineError::BadParameters;

    assert_eq!(
        kdf::argon2id(b"p", &salt, 0, 1, 1, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, 7, 1, 1, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, 64, 0, 1, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, 64, 17, 1, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, 64, 1, 0, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, 64, 1, 9, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, kdf::MAX_MEMORY_KIB + 1, 1, 1, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt[..7], 64, 1, 1, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &[0u8; 1025], 64, 1, 1, &mut out).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, 64, 1, 1, &mut [0u8; 15]).unwrap_err(),
        bad
    );
    assert_eq!(
        kdf::argon2id(b"p", &salt, 64, 1, 1, &mut [0u8; 65]).unwrap_err(),
        bad
    );
}

#[test]
fn argon2id_accepts_an_empty_password() {
    let mut out = [0u8; 32];
    kdf::argon2id(b"", &[3u8; 16], 64, 1, 1, &mut out).unwrap();
    assert_ne!(out, [0u8; 32]);
}

// ---------------------------------------------------------------
// Random
// ---------------------------------------------------------------

#[test]
fn random_bytes_differ_and_are_not_zero() {
    let mut a = [0u8; 32];
    let mut b = [0u8; 32];
    random::fill(&mut a).unwrap();
    random::fill(&mut b).unwrap();
    assert_ne!(a, [0u8; 32]);
    assert_ne!(a, b);
    random::fill(&mut []).unwrap();
}
