# Bundle signatures

`mcpb` signs and verifies bundles natively in Blood, in the trailer format of the reference tool
([`src/node/sign.ts`](https://github.com/modelcontextprotocol/mcpb/blob/v2.1.2/src/node/sign.ts), v2.1.2).

> **Warning:** the cryptography used here (`std.crypto` and Blood's `tls` package) is early pre-alpha and
> unaudited. Do not use it in production.

> **A valid signature is not trust.** Verification shows that the bundle is unchanged since the holder of the
> embedded certificate's key signed it. Anyone can sign a bundle with a certificate they made themselves. The
> certificate chain, validity period, key usage, revocation and names are **not** checked. Compare the returned
> fingerprint with one you obtained some other way.

## Format

```
bundle ZIP | "MCPB_SIG_V1" | length (u32, little-endian) | CMS signature (DER) | "MCPB_SIG_END"
```

The signature is a detached CMS (PKCS #7) `SignedData` over every byte before `MCPB_SIG_V1`.

## API

```blood
pub fn unsigned_size(data: [u8]) -> u64 fails { Error }
pub fn sign(data: [u8], cert_pem: str, key_pem: str) -> Vec<u8> fails { Error }
pub fn verify_signature(data: [u8]) -> str fails { Error }
```

None of them needs a capability.

- `unsigned_size` returns `data.len` for an unsigned bundle and the length of the original bundle for a signed
  one. Archive functions take unsigned ZIP data, so pass them `data[0..mcpb.unsigned_size(data)?]`.
- `sign` returns the signed bundle. It fails if the bundle is already signed.
- `verify_signature` returns the lowercase hex SHA-256 fingerprint of the signer certificate (DER). It fails
  for an unsigned bundle and for an invalid or unsupported signature.

## Certificates

X.509 version 3 certificates are parsed by `tls`. `tls` does not accept version 1, so for those only the
public key (RSA, ECDSA P-256 or P-384) is read, with the DER reader of `tls`. LibreSSL's `openssl req -x509`
makes version 1 certificates, so `mcpb sign --self-signed` on macOS does too. Both versions work for signing
and verification. Version 2 certificates are rejected.

## Signing

`cert_pem` holds the signer certificate first, then any intermediates (8 certificates at most), all of which
are embedded. `key_pem` is exactly one unencrypted PEM block: PKCS #8, SEC1 (`EC PRIVATE KEY`) or PKCS #1
(`RSA PRIVATE KEY`). Remove the `EC PARAMETERS` block that `openssl ecparam -genkey` writes (`-noout`), and
any explanatory text around the blocks.

| Key | Signature | Digest |
|---|---|---|
| RSA, 2048 to 4096 bit | RSASSA-PSS, 32-byte salt | SHA-256 |
| ECDSA P-256 | ECDSA (RFC 6979) | SHA-256 |
| ECDSA P-384 | ECDSA (RFC 6979) | SHA-384 |

Ed25519 keys are rejected. RSA PKCS #1 v1.5 signatures are not produced, because `tls` offers no operation
for them. Signatures are deterministic and carry the `contentType` and `messageDigest` signed attributes,
without a signing time.

## Verification

Accepted:

- exactly one signer, identified by issuer and serial number, with its certificate embedded;
- signed attributes with one `contentType` (`data`) and one `messageDigest`;
- SHA-256, SHA-384 or SHA-512;
- RSA PKCS #1 v1.5, RSASSA-PSS (MGF1 and salt length matching the digest), ECDSA P-256 or P-384;
- RSA keys of 2048 to 8192 bits with a public exponent of at least 65537.

Everything else is rejected, including attached content, signatures without signed attributes, signers
identified by subject key identifier, Ed25519, SHA-1, BER (non-DER) lengths and signatures over 1 MiB.
Signing time, unsigned attributes and CRLs are ignored.

Only the signer's public key takes part in the check. Other certificate contents, and CMS fields outside the
signed attributes, can be altered without breaking verification. An altered certificate has a different
fingerprint, so rely on the fingerprint and not on anything else in the certificate.

A trailer counts only when `MCPB_SIG_END` is the last thing in the file. A file ending in the footer without a
matching header and length is an error. Bytes appended after a signed bundle make it unsigned; the reference
tool ignores them instead.

## Interoperability

| Direction | Result |
|---|---|
| Sign with `mcpb sign` 2.1.2 (RSA), verify here | Verifies |
| Sign with `mcpb sign --self-signed` 2.1.2 (LibreSSL, version 1 certificate), verify here | Verifies |
| Sign with `openssl cms -sign -binary -outform DER`, verify here | Verifies (RSA, RSA-PSS, ECDSA) |
| Sign here, verify with `openssl cms -verify -binary` | Verifies (RSA-PSS, ECDSA) |
| Sign here, `mcpb unsign` 2.1.2 | Restores the original bundle |
| Sign here, `mcpb verify` 2.1.2 | Reports "not signed" |

The last row is a limitation of the reference tool: its CMS library (`node-forge`) does not implement PKCS #7
verification, so `mcpb verify` 2.1.2 reports bundles it signed itself as unsigned too. `node-forge` also cannot
read ECDSA certificates.

To check a signature with OpenSSL, split the signed file at the last `MCPB_SIG_V1` into the content and the DER
(skip the 4 length bytes and drop the 12-byte footer), then run:

```fish
openssl cms -verify -binary -inform DER -in signature.der -content bundle.mcpb -noverify -out /dev/null
```

`-noverify` skips the certificate chain, which this library does not check either.
