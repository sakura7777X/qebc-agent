# Engineering security review

This is a review of implementation choices and tests, not an independent audit.

## Cryptographic composition

- The main age file key remains the upstream 16-byte key. Each short wrapper is
  a complete two-layer native hybrid age encryption of a context plus that key.
  No ciphertext is passed into a raw Recipient.Wrap as a file key.
- The pair order, canonical IDs, file ID and context are checked before returning
  the file key. All three records are validated, not just a selected record.
- A composite identity requires two distinct private key contents. Tests manually
  try a single key against both layers, in addition to rejecting single-key API
  inputs, so an API count check is not the only threshold evidence.
- Exclusive labels reject ordinary/multiple recipient paths. Production callers
  pass only the threshold recipient. Decryptors pass only the composite identity.
- The main age header MAC binds all arguments and all wrapper bodies. The app
  waits for age.Decrypt to succeed before creating a plaintext temporary. Tests
  cover valid encrypted but incorrect inner context as well as corrupted headers.
- Deleting a wrapper is detectable denial of service; the explicitly selected
  format does not tolerate missing records or offer unauthenticated recovery.
- All bulk encryption/authentication, nested hybrid KEM/HPKE, HKDF and MAC logic
  comes from official age / filippo.io/hpke / Go / golang.org/x/crypto.
- No sender signature is supplied. A valid newly encrypted replacement cannot
  be detected without an independently trusted authenticity mechanism.

## Parsing and files

- Public/private files, full header and nested buffers have separate hard limits.
  Custom context is fixed-width; body framing is the official age v1 encoding.
- Linux publication uses directory descriptors and renameat2(RENAME_NOREPLACE).
  Cache operations use no-follow directory traversal, current-user ownership,
  mode checks, no-follow regular-file reads, hardlink rejection and directory
  flock serialization. CLI import does not silently replace a different key.
- Windows temporary files request a protected creator/SYSTEM DACL. The app checks
  persistent ACL support and rejects inability to verify protection. Output uses
  MoveFileEx without REPLACE_EXISTING. It requests WRITE_DAC only on newly created
  objects to reapply the same protected DACL when necessary, before writing data.
- Files are fsynced and closed before atomic publication. Linux directory fsync
  is best effort after commit. Cancellation after publication can race with the
  successful completion notification; published fully authenticated results are
  never deleted as a response to a late cancellation.
- Protected plaintext temporaries exist during payload processing, then are
  deleted on normal failure. Forced termination / system refusal to unlink may
  leave them. This is not secure erase, swap protection or a memory compromise
  defense. Public-key replacement by the same user/root remains possible.
- Go buffers we own are cleared where practical; upstream keys, string copies
  and GC/runtime buffers cannot all be guaranteed erased. Windows uses one
  unsafe.Sizeof solely for the platform SecurityAttributes structure size.
  Cryptography contains no application-written unsafe code.

## Dependencies and platform scope

- go.mod/go.sum/vendor pin build inputs. The official age API/implementation and
  its current hardening release are reused, not pasted and renamed.
- Walk/Win are old native-window libraries, used only by the two Windows GUIs;
  encryption and CLI recovery do not depend on Walk. Common-controls, OS support,
  long-path and per-monitor DPI manifest resources are embedded.
- The Windows CLI is an independent executable for recovery if a window fails.
  Windows 10/11 real-machine GUI, high DPI, ACL, long path and native cancellation
  behavior require explicit verification; Wine evidence is reported separately.
- No runtime network client, telemetry, updater, plugin invocation or secret log
  has been added. Toolchain/dependency downloads are build-time operations.
- Keep every historical key set labeled by its fingerprint. Cache replacement
  changes future encryption only and does not migrate old backups.

The remaining human review priorities are the nested threshold composition,
malicious-input handling, Windows permissions/publication and GUI lifecycle,
and all limitations explicitly listed above. No claim of proof of security or
formal independent cryptographic audit is made.
