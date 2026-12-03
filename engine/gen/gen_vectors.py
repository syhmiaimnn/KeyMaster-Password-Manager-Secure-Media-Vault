"""Makes the known-answer test vectors for the KeyMaster Rust engine.

Both reference implementations are independent of the Rust code:
  AES-256-GCM : OpenSSL (through the Python `cryptography` package)
  Argon2id    : the reference C implementation (libargon2, through ctypes)
The same vectors go to the Rust tests and to the Dart tests, so Rust, Dart and
the references must all agree.
"""
import ctypes, json, sys
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

lib = ctypes.CDLL('libargon2.so.1')
lib.argon2id_hash_raw.argtypes = [ctypes.c_uint32, ctypes.c_uint32, ctypes.c_uint32,
                                  ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t,
                                  ctypes.c_char_p, ctypes.c_size_t]
lib.argon2id_hash_raw.restype = ctypes.c_int

def argon2id(pwd, salt, m, t, p, n):
    out = ctypes.create_string_buffer(n)
    rc = lib.argon2id_hash_raw(t, m, p, pwd, len(pwd), salt, len(salt), out, n)
    assert rc == 0, rc
    return out.raw

def gcm(key, nonce, aad, pt):
    return AESGCM(key).encrypt(nonce, pt, aad)  # ciphertext || 16-byte tag

# --- sanity: published NIST/McGrew-Viega test case 16 (AES-256, with AAD) ---
k16 = bytes.fromhex('feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308')
iv16 = bytes.fromhex('cafebabefacedbaddecaf888')
p16 = bytes.fromhex('d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
                    '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39')
a16 = bytes.fromhex('feedfacedeadbeeffeedfacedeadbeefabaddad2')
out16 = gcm(k16, iv16, a16, p16)
assert out16[-16:].hex() == '76fc6ece0f4e1768cddf8853bb2d551b', out16[-16:].hex()
# --- sanity: RFC 9106 style check of libargon2 itself is covered by the C library's own tests ---

aes = []
def add_aes(name, key, nonce, aad, pt):
    sealed = nonce + gcm(key, nonce, aad, pt)
    aes.append(dict(name=name, key=key.hex(), aad=aad.hex(), plain=pt.hex(), sealed=sealed.hex()))

key_a = bytes(range(32))
key_b = bytes(31 - i for i in range(32))
add_aes('empty message', key_a, bytes(range(12)), b'', b'')
add_aes('short text with AAD', key_a, bytes(range(12, 24)), b'keymaster:v1:wrapped-vault-key', 'KeyMaster'.encode())
add_aes('32-byte vault key', key_b, bytes(range(100, 112)), b'keymaster:v1:vault-items', bytes(range(200, 232)))
add_aes('1000 bytes', key_a, bytes(range(50, 62)), b'keymaster:v1:photo:abc:full', bytes(i % 251 for i in range(1000)))
add_aes('NIST test case 16', k16, iv16, a16, p16)

argon = []
def add_argon(name, pwd, salt, m, t, p, n):
    argon.append(dict(name=name, password=pwd.hex(), salt=salt.hex(), memory=m, iterations=t, lanes=p, length=n,
                      hash=argon2id(pwd, salt, m, t, p, n).hex()))

add_argon('KeyMaster settings (19456 KiB, 2 passes, 1 lane)', b'123456', bytes(range(16)), 19456, 2, 1, 32)
add_argon('small and fast (64 KiB, 1 pass, 1 lane)', b'KeyMaster', bytes(range(16, 32)), 64, 1, 1, 32)
add_argon('two lanes (256 KiB, 2 passes, 2 lanes)', b'654321', bytes(range(32, 48)), 256, 2, 2, 32)
add_argon('64-byte output (128 KiB, 3 passes, 1 lane)', 'pinäöü'.encode(), bytes(range(48, 64)), 128, 3, 1, 64)

json.dump(dict(aes=aes, argon=argon), open(sys.argv[1], 'w'), indent=1)
print(len(aes), 'AES vectors,', len(argon), 'Argon2id vectors; NIST tag matches the published value')
