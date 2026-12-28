#!/usr/bin/env python3
"""Signs each asset of a gnustep-packager update feed with Ed25519.

Usage: sign-update-feed.py <feed.json> <asset-directory>
       sign-update-feed.py --self-test

Adds two signatures to every asset in the feed whose file is in
<asset-directory>; an asset without its file is an error:
- "edSignature": base64, over the asset file's bytes, as Sparkle's
  sign_update makes;
- "versionSignature": base64, over gnustep-packager's version message (its
  docs/update-feed-contract.md): "gnustep-packager-update-v1", the package
  id, the release version, the feed's channel, the asset's platform and the
  file's sha256, one per line. Updaters built with gnustep-packager v0.1.9 or
  later refuse an asset without it, so a feed can't offer an older genuine
  release as a newer one, or one platform's file to another.
The asset's sha256 must match its file. The private key is
Sparkle's, from UPDATE_ED_PRIVATE_KEY: base64 of the 32-byte seed (or of
seed + public key, 64 bytes). When UPDATE_ED_PUBLIC_KEY is set (base64), the
key's public half must match it, so a wrong secret fails here rather than in
every installed copy. Signs with the openssl command (3.0 or later). --self-test checks both
signatures against the contract's test vector.
"""

import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile

# PKCS#8 for an Ed25519 private key, before the 32-byte seed (RFC 8410).
PKCS8_ED25519_PREFIX = bytes.fromhex("302e020100300506032b657004220420")

VERSION_MESSAGE_HEADER = "gnustep-packager-update-v1"

# gnustep-packager's docs/update-feed-contract.md, "Test vector". A test key:
# the packager refuses its public key in a manifest.
TEST_SEED = b"gnustep-packager test key, never"
TEST_PUBLIC_KEY = "Ll6BcPIwCiJWeu8fUhAG52rU62luKpZdTNsdJBfgxIs="
TEST_ASSET = b"not really an installer"
TEST_SHA256 = "110499c3d4d34a94a1ea70ae7e7353d32708e043bc0ccee13ec9fbdb7a9d20b1"
TEST_ED_SIGNATURE = "OontQOUseqhwI8bs9WutMZpDP8CsAJ7VAmIO0CC3B40C29NAXAk7mHaLJVtbDOQxK+tUxuneXomb1b8VAoQ7Bw=="
TEST_VERSION_SIGNATURE = "OznddanxdN2fuBl7/hJlwqj+rFthQ+ItcaDcH25RKtjymCuDudMpn+23Ynocc+6d8im05LYjMhCWnaGyK39+BA=="


def fail(message):
    sys.stderr.write("sign-update-feed: " + message + "\n")
    sys.exit(1)


def private_key_pem(seed):
    der = PKCS8_ED25519_PREFIX + seed
    body = base64.encodebytes(der).decode("ascii")
    return "-----BEGIN PRIVATE KEY-----\n" + body + "-----END PRIVATE KEY-----\n"


def openssl(arguments, data=None):
    result = subprocess.run(["openssl"] + arguments, input=data, capture_output=True)
    if result.returncode != 0:
        fail("openssl " + arguments[0] + " failed: " + result.stderr.decode("utf-8", "replace").strip())
    return result.stdout


def version_message(package_id, version, channel, platform, sha256):
    parts = [VERSION_MESSAGE_HEADER, package_id, version, channel, platform, sha256]
    for part in parts:
        if not isinstance(part, str) or not part or "\n" in part or "\r" in part:
            fail("the version message needs a package id, version, channel, platform and sha256 "
                 "without line breaks; got %r." % (parts[1:],))
    return "\n".join(parts).encode("utf-8")


def write_key(work, seed):
    key_path = os.path.join(work, "key.pem")
    descriptor = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, "w") as handle:
        handle.write(private_key_pem(seed))
    return key_path


def public_key_of(key_path):
    # The public key is the last 32 bytes of its SubjectPublicKeyInfo.
    return openssl(["pkey", "-in", key_path, "-pubout", "-outform", "DER"])[-32:]


def sign_file(key_path, path):
    signature = openssl(["pkeyutl", "-sign", "-inkey", key_path, "-rawin", "-in", path])
    if len(signature) != 64:
        fail("openssl made a %d-byte signature for %s." % (len(signature), path))
    return base64.b64encode(signature).decode("ascii")


def sign_bytes(key_path, work, data):
    path = os.path.join(work, "message.bin")
    with open(path, "wb") as handle:
        handle.write(data)
    try:
        return sign_file(key_path, path)
    finally:
        os.remove(path)


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def self_test():
    with tempfile.TemporaryDirectory() as work:
        key_path = write_key(work, TEST_SEED)
        public_key = base64.b64encode(public_key_of(key_path)).decode("ascii")
        asset_path = os.path.join(work, "asset.bin")
        with open(asset_path, "wb") as handle:
            handle.write(TEST_ASSET)
        sha256 = sha256_of(asset_path)
        message = version_message("com.example.MyGNUstepApp", "1.2.3", "stable", "windows-x64", sha256)
        results = [
            ("public key", public_key, TEST_PUBLIC_KEY),
            ("sha256", sha256, TEST_SHA256),
            ("message length", len(message), 141),
            ("edSignature", sign_file(key_path, asset_path), TEST_ED_SIGNATURE),
            ("versionSignature", sign_bytes(key_path, work, message), TEST_VERSION_SIGNATURE),
        ]
    failed = [name for name, got, want in results if got != want]
    for name, got, want in results:
        print("%s %s: %s" % ("ok  " if got == want else "FAIL", name, got))
    if failed:
        fail("self-test failed: " + ", ".join(failed))
    print("sign-update-feed: self-test passed")


def main():
    if len(sys.argv) == 2 and sys.argv[1] == "--self-test":
        self_test()
        return
    if len(sys.argv) != 3:
        sys.stderr.write(__doc__)
        sys.exit(2)
    feed_path, asset_dir = sys.argv[1], sys.argv[2]

    encoded = os.environ.get("UPDATE_ED_PRIVATE_KEY", "").strip()
    if not encoded:
        fail("UPDATE_ED_PRIVATE_KEY is not set.")
    try:
        key = base64.b64decode(encoded, validate=True)
    except ValueError:
        fail("UPDATE_ED_PRIVATE_KEY is not base64.")
    if len(key) not in (32, 64):
        fail("UPDATE_ED_PRIVATE_KEY must be a 32-byte Ed25519 seed (or seed + public key), not %d bytes." % len(key))
    seed = key[:32]

    with tempfile.TemporaryDirectory() as work:
        key_path = write_key(work, seed)
        public_key = public_key_of(key_path)
        expected = os.environ.get("UPDATE_ED_PUBLIC_KEY", "").strip()
        if expected and base64.b64decode(expected) != public_key:
            fail("the private key's public key is %s, not UPDATE_ED_PUBLIC_KEY." % base64.b64encode(public_key).decode("ascii"))

        with open(feed_path, "r", encoding="utf-8-sig") as handle:
            feed = json.load(handle)

        package_id = (feed.get("package") or {}).get("id")
        # The packager writes the manifest's channel; "stable" when it sets none.
        channel = feed.get("channel") or "stable"

        signed = 0
        for release in feed.get("releases", []):
            for asset in release.get("assets", []):
                name = asset.get("name", "")
                path = os.path.join(asset_dir, os.path.basename(name))
                if not name or not os.path.isfile(path):
                    fail("no file for the feed's asset %r in %s." % (name, asset_dir))
                sha256 = sha256_of(path)
                listed = asset.get("sha256")
                if listed is not None and listed.lower() != sha256:
                    fail("the feed lists sha256 %s for %s, but the file's is %s." % (listed, name, sha256))
                asset["sha256"] = sha256
                if not asset.get("platform"):
                    fail("the feed's asset %r has no platform (gnustep-packager v0.1.9 or later writes it)." % name)
                message = version_message(package_id, release.get("version"), channel, asset["platform"], sha256)
                asset["edSignature"] = sign_file(key_path, path)
                asset["versionSignature"] = sign_bytes(key_path, work, message)
                signed += 1

    if signed == 0:
        fail("the feed has no assets to sign.")

    with open(feed_path, "w", encoding="utf-8") as handle:
        json.dump(feed, handle, indent=2)
        handle.write("\n")
    print("Signed %d asset(s) in %s with public key %s" % (signed, feed_path, base64.b64encode(public_key).decode("ascii")))


if __name__ == "__main__":
    main()
