"""Turns vectors.json into the Rust test data file and the Dart vectors file."""
import json, sys, textwrap

v = json.load(open('vectors.json'))
RUST_OUT, DART_OUT = sys.argv[1], sys.argv[2]

def rs_str(s):
    return '"' + s + '"'

rust = ['//! Known-answer test vectors, made by `gen/gen_vectors.py` with two tools that',
        '//! are independent of this crate: OpenSSL (AES-256-GCM) and the reference C',
        '//! implementation of Argon2 (libargon2). Do not edit by hand.',
        '',
        '#![allow(dead_code)]',
        '',
        'pub fn hex(text: &str) -> Vec<u8> {',
        '    assert!(text.len() % 2 == 0, "odd hex length");',
        '    (0..text.len())',
        '        .step_by(2)',
        '        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).expect("bad hex"))',
        '        .collect()',
        '}',
        '',
        'pub struct AesVector {',
        '    pub name: &\'static str,',
        '    pub key: &\'static str,',
        '    pub aad: &\'static str,',
        '    pub plain: &\'static str,',
        '    /// nonce (12) + ciphertext + tag (16)',
        '    pub sealed: &\'static str,',
        '}',
        '',
        'pub struct ArgonVector {',
        '    pub name: &\'static str,',
        '    pub password: &\'static str,',
        '    pub salt: &\'static str,',
        '    pub memory: u32,',
        '    pub iterations: u32,',
        '    pub lanes: u32,',
        '    pub length: usize,',
        '    pub hash: &\'static str,',
        '}',
        '',
        'pub const AES_VECTORS: &[AesVector] = &[']
for a in v['aes']:
    rust += ['    AesVector {',
             f'        name: {rs_str(a["name"])},',
             f'        key: {rs_str(a["key"])},',
             f'        aad: {rs_str(a["aad"])},',
             f'        plain: {rs_str(a["plain"])},',
             f'        sealed: {rs_str(a["sealed"])},',
             '    },']
rust += ['];', '', 'pub const ARGON_VECTORS: &[ArgonVector] = &[']
for a in v['argon']:
    rust += ['    ArgonVector {',
             f'        name: {rs_str(a["name"])},',
             f'        password: {rs_str(a["password"])},',
             f'        salt: {rs_str(a["salt"])},',
             f'        memory: {a["memory"]},',
             f'        iterations: {a["iterations"]},',
             f'        lanes: {a["lanes"]},',
             f'        length: {a["length"]},',
             f'        hash: {rs_str(a["hash"])},',
             '    },']
rust += ['];', '']
open(RUST_OUT, 'w').write('\n'.join(rust))

def ds(s):
    return "'" + s.replace("'", "\\'") + "'"

dart = ['// Known-answer test vectors for the crypto engine. Do not edit by hand.',
        '//',
        '// Made with two tools that are independent of both the Rust engine and the',
        '// Dart cryptography package: OpenSSL (AES-256-GCM) and the reference C',
        '// implementation of Argon2 (libargon2). The Rust tests use the same values,',
        '// so Rust, Dart and the references must all agree.',
        '',
        '/// One AES-256-GCM case. All fields are lowercase hex.',
        'class AesVector {',
        '  const AesVector({',
        '    required this.name,',
        '    required this.key,',
        '    required this.aad,',
        '    required this.plain,',
        '    required this.sealed,',
        '  });',
        '',
        '  final String name;',
        '  final String key;',
        '  final String aad;',
        '  final String plain;',
        '',
        '  /// nonce (12 bytes) + ciphertext + tag (16 bytes)',
        '  final String sealed;',
        '}',
        '',
        '/// One Argon2id case. Password, salt and hash are lowercase hex.',
        'class ArgonVector {',
        '  const ArgonVector({',
        '    required this.name,',
        '    required this.password,',
        '    required this.salt,',
        '    required this.memory,',
        '    required this.iterations,',
        '    required this.lanes,',
        '    required this.length,',
        '    required this.hash,',
        '  });',
        '',
        '  final String name;',
        '  final String password;',
        '  final String salt;',
        '  final int memory;',
        '  final int iterations;',
        '  final int lanes;',
        '  final int length;',
        '  final String hash;',
        '}',
        '',
        'const List<AesVector> aesVectors = [']
for a in v['aes']:
    dart += ['  AesVector(',
             f'    name: {ds(a["name"])},',
             f'    key: {ds(a["key"])},',
             f'    aad: {ds(a["aad"])},',
             f'    plain: {ds(a["plain"])},',
             f'    sealed: {ds(a["sealed"])},',
             '  ),']
dart += ['];', '', 'const List<ArgonVector> argonVectors = [']
for a in v['argon']:
    dart += ['  ArgonVector(',
             f'    name: {ds(a["name"])},',
             f'    password: {ds(a["password"])},',
             f'    salt: {ds(a["salt"])},',
             f'    memory: {a["memory"]},',
             f'    iterations: {a["iterations"]},',
             f'    lanes: {a["lanes"]},',
             f'    length: {a["length"]},',
             f'    hash: {ds(a["hash"])},',
             '  ),']
dart += ['];', '']
open(DART_OUT, 'w').write('\n'.join(dart))
print('ok')
