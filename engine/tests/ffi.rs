//! Tests of the C interface, called the way Dart calls it: raw pointers,
//! lengths and return codes.

mod common;

use common::{hex, AES_VECTORS, ARGON_VECTORS};
use keymaster_engine::cipher;
use keymaster_engine::ffi::*;
use keymaster_engine::{EngineError, ABI_VERSION};
use std::ptr::{null, null_mut};

const OK: i32 = 0;
const NULL_POINTER: i32 = EngineError::NullPointer as i32;
const BAD_KEY: i32 = EngineError::BadKeyLength as i32;
const TOO_SMALL: i32 = EngineError::BufferTooSmall as i32;
const AUTH: i32 = EngineError::AuthenticationFailed as i32;
const BAD_PARAMS: i32 = EngineError::BadParameters as i32;
const SHORT: i32 = EngineError::InputTooShort as i32;

fn key() -> Vec<u8> {
    (0u8..32).collect()
}

/// Seals through the C interface with the exact output size.
fn seal(key: &[u8], aad: &[u8], plain: &[u8]) -> (i32, Vec<u8>) {
    let mut out = vec![0u8; plain.len() + 28];
    let mut written = 0usize;
    let code = unsafe {
        km_aes256gcm_seal(
            key.as_ptr(),
            key.len(),
            aad.as_ptr(),
            aad.len(),
            plain.as_ptr(),
            plain.len(),
            out.as_mut_ptr(),
            out.len(),
            &mut written,
        )
    };
    out.truncate(written);
    (code, out)
}

fn open(key: &[u8], aad: &[u8], sealed: &[u8]) -> (i32, Vec<u8>) {
    let mut out = vec![0u8; sealed.len().saturating_sub(28)];
    let mut written = 0usize;
    let code = unsafe {
        km_aes256gcm_open(
            key.as_ptr(),
            key.len(),
            aad.as_ptr(),
            aad.len(),
            sealed.as_ptr(),
            sealed.len(),
            out.as_mut_ptr(),
            out.len(),
            &mut written,
        )
    };
    out.truncate(written);
    (code, out)
}

#[test]
fn abi_version_is_the_one_dart_expects() {
    assert_eq!(km_engine_abi_version(), ABI_VERSION);
    assert_eq!(ABI_VERSION, 1);
}

#[test]
fn error_codes_never_change() {
    // These numbers are also written in native_engine.dart.
    assert_eq!(EngineError::NullPointer.code(), -1);
    assert_eq!(EngineError::BadKeyLength.code(), -2);
    assert_eq!(EngineError::BufferTooSmall.code(), -3);
    assert_eq!(EngineError::AuthenticationFailed.code(), -4);
    assert_eq!(EngineError::BadParameters.code(), -5);
    assert_eq!(EngineError::RandomFailure.code(), -6);
    assert_eq!(EngineError::Internal.code(), -7);
    assert_eq!(EngineError::InputTooShort.code(), -8);
}

#[test]
fn seal_and_open_round_trip_through_the_c_interface() {
    let key = key();
    for plain in [&b""[..], b"x", b"KeyMaster", &[7u8; 5000][..]] {
        let (code, sealed) = seal(&key, b"aad", plain);
        assert_eq!(code, OK);
        assert_eq!(sealed.len(), plain.len() + 28);
        let (code, back) = open(&key, b"aad", &sealed);
        assert_eq!(code, OK);
        assert_eq!(back, plain);
    }
}

#[test]
fn the_c_interface_and_the_rust_api_read_each_others_data() {
    let key = key();
    let (code, sealed) = seal(&key, b"a", b"from the C side");
    assert_eq!(code, OK);
    assert_eq!(
        cipher::open(&key, b"a", &sealed).unwrap().as_slice(),
        b"from the C side"
    );
    let sealed = cipher::seal(&key, b"a", b"from the Rust side").unwrap();
    let (code, back) = open(&key, b"a", &sealed);
    assert_eq!(code, OK);
    assert_eq!(back, b"from the Rust side");
}

#[test]
fn the_c_interface_reads_the_reference_vectors() {
    for v in AES_VECTORS {
        let (code, plain) = open(&hex(v.key), &hex(v.aad), &hex(v.sealed));
        assert_eq!(code, OK, "{}", v.name);
        assert_eq!(plain, hex(v.plain), "{}", v.name);
    }
}

#[test]
fn empty_buffers_may_be_null() {
    let key = key();
    let mut out = [0u8; 28];
    let mut written = 0usize;
    // Empty message and empty AAD, both null.
    let code = unsafe {
        km_aes256gcm_seal(
            key.as_ptr(),
            key.len(),
            null(),
            0,
            null(),
            0,
            out.as_mut_ptr(),
            out.len(),
            &mut written,
        )
    };
    assert_eq!(code, OK);
    assert_eq!(written, 28);

    let plain_out = [0u8; 0];
    let mut plain_written = 99usize;
    let code = unsafe {
        km_aes256gcm_open(
            key.as_ptr(),
            key.len(),
            null(),
            0,
            out.as_ptr(),
            out.len(),
            null_mut(),
            plain_out.len(),
            &mut plain_written,
        )
    };
    assert_eq!(code, OK);
    assert_eq!(plain_written, 0);
}

#[test]
fn a_null_pointer_with_a_length_is_refused() {
    let key = key();
    let mut out = [0u8; 64];
    let mut written = 0usize;
    unsafe {
        // key
        assert_eq!(
            km_aes256gcm_seal(
                null(),
                32,
                null(),
                0,
                null(),
                0,
                out.as_mut_ptr(),
                64,
                &mut written
            ),
            NULL_POINTER
        );
        // plain
        assert_eq!(
            km_aes256gcm_seal(
                key.as_ptr(),
                32,
                null(),
                0,
                null(),
                5,
                out.as_mut_ptr(),
                64,
                &mut written
            ),
            NULL_POINTER
        );
        // aad
        assert_eq!(
            km_aes256gcm_seal(
                key.as_ptr(),
                32,
                null(),
                4,
                null(),
                0,
                out.as_mut_ptr(),
                64,
                &mut written
            ),
            NULL_POINTER
        );
        // output
        assert_eq!(
            km_aes256gcm_seal(
                key.as_ptr(),
                32,
                null(),
                0,
                null(),
                0,
                null_mut(),
                28,
                &mut written
            ),
            NULL_POINTER
        );
        // the length pointer is never optional
        assert_eq!(
            km_aes256gcm_seal(
                key.as_ptr(),
                32,
                null(),
                0,
                null(),
                0,
                out.as_mut_ptr(),
                64,
                null_mut()
            ),
            NULL_POINTER
        );
        assert_eq!(
            km_aes256gcm_open(
                key.as_ptr(),
                32,
                null(),
                0,
                out.as_ptr(),
                64,
                out.as_mut_ptr(),
                64,
                null_mut()
            ),
            NULL_POINTER
        );
        assert_eq!(km_random_bytes(null_mut(), 8), NULL_POINTER);
        assert_eq!(
            km_argon2id(
                null(),
                6,
                [0u8; 16].as_ptr(),
                16,
                64,
                1,
                1,
                out.as_mut_ptr(),
                32
            ),
            NULL_POINTER
        );
    }
}

#[test]
fn a_small_buffer_gets_the_needed_size() {
    let key = key();
    let plain = [1u8; 100];
    let mut tiny = [0u8; 10];
    let mut written = 0usize;
    let code = unsafe {
        km_aes256gcm_seal(
            key.as_ptr(),
            32,
            null(),
            0,
            plain.as_ptr(),
            plain.len(),
            tiny.as_mut_ptr(),
            tiny.len(),
            &mut written,
        )
    };
    assert_eq!(code, TOO_SMALL);
    assert_eq!(written, 128);
    assert_eq!(
        tiny, [0u8; 10],
        "nothing may be written when it does not fit"
    );

    let (_, sealed) = seal(&key, b"", &plain);
    let mut small = [0u8; 99];
    let code = unsafe {
        km_aes256gcm_open(
            key.as_ptr(),
            32,
            null(),
            0,
            sealed.as_ptr(),
            sealed.len(),
            small.as_mut_ptr(),
            small.len(),
            &mut written,
        )
    };
    assert_eq!(code, TOO_SMALL);
    assert_eq!(written, 100);
    assert_eq!(small, [0u8; 99]);
}

#[test]
fn wrong_keys_and_bad_data_give_the_right_codes() {
    let key = key();
    let (_, sealed) = seal(&key, b"aad", b"secret");

    let mut wrong = key.clone();
    wrong[31] ^= 1;
    assert_eq!(open(&wrong, b"aad", &sealed).0, AUTH);
    assert_eq!(open(&key, b"other", &sealed).0, AUTH);
    assert_eq!(open(&key[..31], b"aad", &sealed).0, BAD_KEY);
    assert_eq!(seal(&key[..16], b"", b"x").0, BAD_KEY);
    assert_eq!(open(&key, b"aad", &sealed[..27]).0, SHORT);

    let mut changed = sealed.clone();
    let last = changed.len() - 1;
    changed[last] ^= 0x80;
    assert_eq!(open(&key, b"aad", &changed).0, AUTH);
}

#[test]
fn argon2id_through_the_c_interface_matches_the_reference() {
    for v in ARGON_VECTORS {
        let password = hex(v.password);
        let salt = hex(v.salt);
        let mut out = vec![0u8; v.length];
        let code = unsafe {
            km_argon2id(
                password.as_ptr(),
                password.len(),
                salt.as_ptr(),
                salt.len(),
                v.memory,
                v.iterations,
                v.lanes,
                out.as_mut_ptr(),
                out.len(),
            )
        };
        assert_eq!(code, OK, "{}", v.name);
        assert_eq!(out, hex(v.hash), "{}", v.name);
    }
}

#[test]
fn argon2id_bad_numbers_give_a_code_not_a_crash() {
    let salt = [1u8; 16];
    let mut out = [0u8; 32];
    unsafe {
        assert_eq!(
            km_argon2id(
                b"p".as_ptr(),
                1,
                salt.as_ptr(),
                16,
                0,
                1,
                1,
                out.as_mut_ptr(),
                32
            ),
            BAD_PARAMS
        );
        assert_eq!(
            km_argon2id(
                b"p".as_ptr(),
                1,
                salt.as_ptr(),
                16,
                64,
                0,
                1,
                out.as_mut_ptr(),
                32
            ),
            BAD_PARAMS
        );
        assert_eq!(
            km_argon2id(
                b"p".as_ptr(),
                1,
                salt.as_ptr(),
                4,
                64,
                1,
                1,
                out.as_mut_ptr(),
                32
            ),
            BAD_PARAMS
        );
        assert_eq!(
            km_argon2id(
                b"p".as_ptr(),
                1,
                salt.as_ptr(),
                16,
                64,
                1,
                1,
                out.as_mut_ptr(),
                8
            ),
            BAD_PARAMS
        );
        assert_eq!(
            km_argon2id(
                b"p".as_ptr(),
                1,
                salt.as_ptr(),
                16,
                u32::MAX,
                1,
                1,
                out.as_mut_ptr(),
                32
            ),
            BAD_PARAMS
        );
    }
}

#[test]
fn random_bytes_through_the_c_interface() {
    let mut a = [0u8; 32];
    let mut b = [0u8; 32];
    unsafe {
        assert_eq!(km_random_bytes(a.as_mut_ptr(), a.len()), OK);
        assert_eq!(km_random_bytes(b.as_mut_ptr(), b.len()), OK);
        assert_eq!(km_random_bytes(null_mut(), 0), OK);
    }
    assert_ne!(a, [0u8; 32]);
    assert_ne!(a, b);
}
