#!/usr/bin/env python3
"""Reference implementation of the ClipBridge pairing and message crypto.

Prints fixed test vectors that the firmware self-test (firmware/main/cb_crypto.c)
and the Flutter unit tests (app/test/crypto_test.dart) check against.
See docs/protocol.md. Requires: pip install cryptography
"""
import hashlib
import json
import struct

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

import ota_sign

COMMIT_LABEL = b"ClipBridge commit v1"
CODE_LABEL = b"ClipBridge pair v1"
SESSION_SALT = b"ClipBridge session v2"
PAIRING_ID_LABEL = b"ClipBridge pairing id v1"
MSG_VERSION = 2
NONCE_PREFIX_APP_TO_DEV = b"\x00\x00\x00\x01"
NONCE_PREFIX_DEV_TO_APP = b"\x00\x00\x00\x02"


def raw_pub(priv: X25519PrivateKey) -> bytes:
    return priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def commitment(dev_pub, app_pub, nd):
    return hashlib.sha256(COMMIT_LABEL + dev_pub + app_pub + nd).digest()


def pair_code(dev_pub, app_pub, nd, na):
    h = hashlib.sha256(CODE_LABEL + dev_pub + app_pub + nd + na).digest()
    return struct.unpack(">I", h[:4])[0] % 1_000_000


def session_key(own_priv, peer_pub, dev_pub, app_pub, nd, na):
    """Fresh per pairing: Nd and Na differ every time, even for the same two keys."""
    shared = own_priv.exchange(X25519PublicKey.from_public_bytes(peer_pub))
    return HKDF(hashes.SHA256(), 32, SESSION_SALT, dev_pub + app_pub + nd + na).derive(shared), shared


def pairing_id(nd, na):
    return hashlib.sha256(PAIRING_ID_LABEL + nd + na).digest()[:8]


def encode_payload(mime: str, data: bytes) -> bytes:
    """Plaintext inside the encryption: [mime length][mime][data]."""
    m = mime.encode()
    assert len(m) < 64
    return bytes([len(m)]) + m + data


def encrypt(key, counter, plaintext, prefix=NONCE_PREFIX_APP_TO_DEV):
    header = bytes([MSG_VERSION]) + struct.pack(">Q", counter)
    nonce = prefix + struct.pack(">Q", counter)
    return header + AESGCM(key).encrypt(nonce, plaintext, header)


def main():
    dev_priv_raw = bytes.fromhex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
    app_priv_raw = bytes.fromhex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb")
    nd = bytes(range(0x10, 0x20))
    na = bytes(range(0xA0, 0xB0))
    counter = 7
    mime = "text/plain"
    content = b"hello, ClipBridge"
    # Computer -> phone: the dongle's reply to a clipboard request.
    reply_counter = 3
    reply_request_id = bytes(range(0xC0, 0xC8))
    reply_content = b"from the computer"
    # Firmware update: a test-only P-256 key (never the real one) and a tiny "image".
    ota_priv = int.from_bytes(hashlib.sha256(b"ClipBridge OTA test key").digest(), "big")
    ota_image = bytes((i * 7) & 0xFF for i in range(100))
    ota_security_version = 3
    ota_version = "v1.2.3-test"

    dev_priv = X25519PrivateKey.from_private_bytes(dev_priv_raw)
    app_priv = X25519PrivateKey.from_private_bytes(app_priv_raw)
    dev_pub, app_pub = raw_pub(dev_priv), raw_pub(app_priv)

    key_dev, shared = session_key(dev_priv, app_pub, dev_pub, app_pub, nd, na)
    key_app, _ = session_key(app_priv, dev_pub, dev_pub, app_pub, nd, na)
    assert key_dev == key_app
    assert session_key(dev_priv, app_pub, dev_pub, app_pub, nd, bytes(16))[0] != key_dev

    ota_key = ec.derive_private_key(ota_priv, ec.SECP256R1())
    ota_manifest = ota_sign.build_manifest(ota_image, ota_security_version, ota_version)
    ota_file = ota_manifest + ota_sign.sign_manifest(ota_key, ota_manifest) + ota_image
    ota_pub = ota_sign.public_bytes(ota_key.public_key())
    assert ota_sign.verify_file(ota_file, ota_pub)["version"] == ota_version

    v = {
        "dev_priv": dev_priv_raw.hex(),
        "app_priv": app_priv_raw.hex(),
        "dev_pub": dev_pub.hex(),
        "app_pub": app_pub.hex(),
        "shared": shared.hex(),
        "nd": nd.hex(),
        "na": na.hex(),
        "commitment": commitment(dev_pub, app_pub, nd).hex(),
        "code": f"{pair_code(dev_pub, app_pub, nd, na):06d}",
        "session_key": key_dev.hex(),
        "pairing_id": pairing_id(nd, na).hex(),
        "app_fingerprint": hashlib.sha256(app_pub).digest()[:8].hex(),
        "counter": counter,
        "mime": mime,
        "content": content.decode(),
        "message": encrypt(key_dev, counter, encode_payload(mime, content)).hex(),
        "reply_counter": reply_counter,
        "reply_request_id": reply_request_id.hex(),
        "reply_content": reply_content.decode(),
        "reply_message": encrypt(
            key_dev, reply_counter, reply_request_id + encode_payload(mime, reply_content),
            NONCE_PREFIX_DEV_TO_APP,
        ).hex(),
        "ota_priv": ota_priv.to_bytes(32, "big").hex(),
        "ota_pub": ota_pub.hex(),
        "ota_image": ota_image.hex(),
        "ota_security_version": ota_security_version,
        "ota_version": ota_version,
        "ota_file": ota_file.hex(),
    }
    print(json.dumps(v, indent=2))


if __name__ == "__main__":
    main()
