# Security Policy

## Reporting a Vulnerability

Report vulnerabilities privately through GitHub's
[private vulnerability reporting](https://github.com/victorlane/hetzner-shirudo-kubernetes/security/advisories/new)
for this repository. Do not open a public issue.

Vulnerabilities in shirudo itself (the kernel patches, the `shirudo` binary, upatches)
belong to the shirudo project: follow its
[security policy](https://github.com/shirudo-dev/shirudo/blob/main/SECURITY.md).

## Known limitation

shirudo nodes use a software TPM, because Hetzner Cloud has no vTPM. Its attestation
evidence is not hardware-rooted. See [shirudo/README.md](shirudo/README.md).
