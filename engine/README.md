# KeyMaster crypto engine (Tier 2)

A small Rust library that does the cryptography for the KeyMaster app:

| Function | What it does |
|---|---|
| `km_aes256gcm_seal` / `km_aes256gcm_open` | AES-256-GCM, 12-byte random nonce, 16-byte tag. Output is `nonce + ciphertext + tag`, the same bytes the Dart code has always written. |
| `km_argon2id` | Argon2id (version 0x13) PIN to key. The app uses 19456 KiB, 2 passes, 1 lane, 32 bytes. |
| `km_random_bytes` | Random bytes from the operating system. |
| `km_engine_abi_version` | The version of this interface (now 1). Dart refuses a library that says another number. |

The app loads it with `dart:ffi` (see `client/lib/native_engine.dart`). If the
library is missing, has another version, or fails its start-up self-check, the
app uses the old Dart code instead. The two produce the same bytes, so a vault
made with one opens with the other.

## Where the proof comes from

`tests/` holds 25 tests. Their expected values (`gen/vectors.json`) were made by
two tools that share no code with this crate:

* AES-256-GCM: OpenSSL, plus the published NIST / McGrew-Viega test case 16.
* Argon2id: the reference C implementation (libargon2).

The same values are used by the Dart tests (`client/lib/engine_vectors.dart`),
so Rust, Dart and the references must all agree. To make them again (needs
Python with the `cryptography` package and `libargon2`):

    cd engine/gen
    python3 -I gen_vectors.py vectors.json
    python3 -I gen_files.py ../tests/common/mod.rs ../../client/lib/engine_vectors.dart

## Building

You do not need Rust on your computer: `.github/workflows/engine.yml` tests and
builds everything on GitHub and uploads the Android libraries as an artifact.
With Rust installed you can also run `cargo test --release` in this folder.

## Safety choices

* Every function returns a code (0 = ok, below 0 = error) and never panics
  across the boundary (`catch_unwind`).
* A wrong key, a changed byte and a changed AAD all give the same
  `AuthenticationFailed`. Nothing is returned for data that fails the check.
* Decrypted data and the Argon2 working memory are wiped (`zeroize`) when no
  longer needed.
* Argon2 numbers are limited (at most 256 MiB, 16 passes, 8 lanes), so a wrong
  call cannot make the phone run out of memory.
* The caller owns every buffer. The engine never keeps a pointer.
* Error numbers never change, because `native_engine.dart` reads them.
