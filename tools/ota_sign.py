#!/usr/bin/env python3
"""Signs ClipBridge firmware images for over-the-air updates. See docs/security.md#firmware-updates.

    tools/ota_sign.py keygen                    new signing key + firmware/main/ota_key.c
    tools/ota_sign.py pubkey                    rewrite firmware/main/ota_key.c from the key
    tools/ota_sign.py sign build/clipbridge.bin -o clipbridge.cbfw
    tools/ota_sign.py verify clipbridge.cbfw    check against the key compiled into the firmware

The private key is read from --key, else $CLIPBRIDGE_OTA_KEY, else
~/.clipbridge/ota-signing-key.pem. It must never be inside the repository.

A .cbfw file is  manifest (80 bytes) || signature (64) || image:

    0   "CBFW"
    4   format (1), 3 zero bytes
    8   image length            u32 BE
    12  security version        u32 BE
    16  SHA-256 of the image    32 bytes
    48  firmware version        32 bytes, UTF-8, NUL-padded (from the image's app descriptor)

The signature is ECDSA P-256 / SHA-256 over the manifest, as r || s (32 bytes each).
Requires: pip install cryptography
"""
import argparse
import hashlib
import os
import re
import struct
import sys
from pathlib import Path

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import (
    decode_dss_signature,
    encode_dss_signature,
)

ROOT = Path(__file__).resolve().parent.parent
KEY_SOURCE = ROOT / "firmware" / "main" / "ota_key.c"
CORE_HEADER = ROOT / "firmware" / "main" / "ota_core.h"
DEFAULT_KEY = Path.home() / ".clipbridge" / "ota-signing-key.pem"

MAGIC = b"CBFW"
FORMAT = 1
MANIFEST_LEN = 80
SIG_LEN = 64
HEADER_LEN = MANIFEST_LEN + SIG_LEN
VERSION_LEN = 32

# ESP-IDF image: 24-byte image header + 8-byte segment header, then esp_app_desc_t
# (magic, secure_version, 2 reserved words, version[32], ...).
APP_DESC_OFFSET = 32
APP_DESC_MAGIC = 0xABCD5432


def build_manifest(image: bytes, security_version: int, version: str) -> bytes:
    v = version.encode()
    if len(v) >= VERSION_LEN:
        raise ValueError(f"version {version!r} is longer than {VERSION_LEN - 1} bytes")
    return (MAGIC + bytes([FORMAT, 0, 0, 0])
            + struct.pack(">II", len(image), security_version)
            + hashlib.sha256(image).digest()
            + v.ljust(VERSION_LEN, b"\0"))


def sign_manifest(key: ec.EllipticCurvePrivateKey, manifest: bytes) -> bytes:
    # Deterministic (RFC 6979) so the same image and key always give the same file.
    der = key.sign(manifest, ec.ECDSA(hashes.SHA256(), deterministic_signing=True))
    r, s = decode_dss_signature(der)
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


def public_bytes(key: ec.EllipticCurvePublicKey) -> bytes:
    """Uncompressed SEC1 point: 0x04 || x || y (65 bytes)."""
    return key.public_bytes(serialization.Encoding.X962,
                            serialization.PublicFormat.UncompressedPoint)


def verify_file(data: bytes, pub: bytes) -> dict:
    """Checks a .cbfw file; returns its manifest fields or raises ValueError."""
    if len(data) < HEADER_LEN or data[:4] != MAGIC or data[4] != FORMAT:
        raise ValueError("not a ClipBridge firmware file")
    manifest, sig, image = data[:MANIFEST_LEN], data[MANIFEST_LEN:HEADER_LEN], data[HEADER_LEN:]
    key = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), pub)
    der = encode_dss_signature(int.from_bytes(sig[:32], "big"), int.from_bytes(sig[32:], "big"))
    try:
        key.verify(der, manifest, ec.ECDSA(hashes.SHA256()))
    except InvalidSignature:
        raise ValueError("signature doesn't match this public key") from None
    length, secver = struct.unpack(">II", manifest[8:16])
    if length != len(image) or hashlib.sha256(image).digest() != manifest[16:48]:
        raise ValueError("image doesn't match the signed manifest")
    return {"length": length, "security_version": secver,
            "version": manifest[48:].rstrip(b"\0").decode()}


def image_version(image: bytes) -> str:
    """The firmware version (git describe) from the image's esp_app_desc_t."""
    desc = image[APP_DESC_OFFSET:APP_DESC_OFFSET + 48]
    if len(desc) < 48 or struct.unpack("<I", desc[:4])[0] != APP_DESC_MAGIC:
        raise ValueError("no ESP-IDF app descriptor; is this the app .bin (not a merged image)?")
    return desc[16:48].split(b"\0")[0].decode()


def source_security_version() -> int:
    m = re.search(r"#define\s+CB_SECURITY_VERSION\s+(\d+)", CORE_HEADER.read_text())
    if not m:
        raise ValueError(f"CB_SECURITY_VERSION not found in {CORE_HEADER}")
    return int(m.group(1))


def source_public_key() -> bytes:
    body = KEY_SOURCE.read_text()
    body = body[body.index("{"):body.index("}")]
    return bytes(int(b, 16) for b in re.findall(r"0x([0-9a-fA-F]{2})", body))


def key_path(arg) -> Path:
    return Path(arg or os.environ.get("CLIPBRIDGE_OTA_KEY") or DEFAULT_KEY).expanduser()


def inside_repo(path: Path) -> bool:
    try:
        path.resolve().relative_to(ROOT)
        return True
    except ValueError:
        return False


def load_key(path: Path) -> ec.EllipticCurvePrivateKey:
    key = serialization.load_pem_private_key(path.read_bytes(), password=None)
    if not isinstance(key, ec.EllipticCurvePrivateKey) or key.curve.name != "secp256r1":
        raise ValueError(f"{path} is not a P-256 private key")
    return key


def write_key_source(pub: bytes) -> None:
    rows = ",\n".join("    " + ", ".join(f"0x{b:02x}" for b in pub[i:i + 13])
                      for i in range(0, len(pub), 13))
    KEY_SOURCE.write_text(
        "/*\n"
        " * Public key that firmware updates must be signed with (ECDSA P-256, uncompressed).\n"
        " * Generated by tools/ota_sign.py; the private key is kept outside the repository.\n"
        " * See docs/security.md#firmware-updates. Not a Secure Boot key.\n"
        " */\n"
        '#include "ota_core.h"\n\n'
        f"const uint8_t ota_signing_pubkey[OTA_PUBKEY_LEN] = {{\n{rows},\n}};\n")


def cmd_keygen(args) -> int:
    path = key_path(args.key)
    if inside_repo(path):
        sys.exit(f"refusing to put the private key inside the repository: {path}")
    if path.exists():
        sys.exit(f"{path} already exists; delete it first if you really mean to replace it")
    key = ec.generate_private_key(ec.SECP256R1())
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption())
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(pem)
    write_key_source(public_bytes(key.public_key()))
    print(f"wrote {path} (keep it secret, back it up)\nwrote {KEY_SOURCE.relative_to(ROOT)}")
    return 0


def cmd_pubkey(args) -> int:
    write_key_source(public_bytes(load_key(key_path(args.key)).public_key()))
    print(f"wrote {KEY_SOURCE.relative_to(ROOT)}")
    return 0


def cmd_sign(args) -> int:
    path = key_path(args.key)
    if inside_repo(path):
        sys.exit(f"the signing key must not be inside the repository: {path}")
    key = load_key(path)
    pub = public_bytes(key.public_key())
    if pub != source_public_key() and not args.rotating_key:
        sys.exit(f"{path} doesn't match {KEY_SOURCE.relative_to(ROOT)}: dongles would reject "
                 "this image. Run `tools/ota_sign.py pubkey` and rebuild, or use the right key.")
    image = Path(args.image).read_bytes()
    version = args.version or image_version(image)
    secver = source_security_version() if args.security_version is None else args.security_version
    manifest = build_manifest(image, secver, version)
    out = manifest + sign_manifest(key, manifest) + image
    verify_file(out, pub)
    Path(args.output).write_bytes(out)
    if args.rotating_key:
        print("signed with a key other than firmware/main/ota_key.c's: only for the release "
              "that moves dongles to the new key")
    print(f"signed {args.image}: version {version}, security version {secver}, "
          f"{len(image)} bytes -> {args.output}")
    return 0


def cmd_verify(args) -> int:
    pub = source_public_key()
    try:
        info = verify_file(Path(args.file).read_bytes(), pub)
    except ValueError as e:
        print(f"FAIL: {e}")
        return 1
    print(f"OK: version {info['version']}, security version {info['security_version']}, "
          f"{info['length']} bytes")
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--key", help=f"private key PEM (default $CLIPBRIDGE_OTA_KEY or {DEFAULT_KEY})")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("keygen", help="create a signing key and write firmware/main/ota_key.c")
    sub.add_parser("pubkey", help="rewrite firmware/main/ota_key.c from the private key")
    s = sub.add_parser("sign", help="sign an app image (build/clipbridge.bin)")
    s.add_argument("image")
    s.add_argument("-o", "--output", required=True)
    s.add_argument("--version", help="override the version read from the image")
    s.add_argument("--security-version", type=int,
                   help="override CB_SECURITY_VERSION from firmware/main/ota_core.h")
    s.add_argument("--rotating-key", action="store_true",
                   help="allow a key other than the one in ota_key.c: for the one release "
                        "that carries a new key, signed with the old one")
    v = sub.add_parser("verify", help="check a .cbfw against firmware/main/ota_key.c")
    v.add_argument("file")
    args = p.parse_args()
    return {"keygen": cmd_keygen, "pubkey": cmd_pubkey, "sign": cmd_sign,
            "verify": cmd_verify}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
