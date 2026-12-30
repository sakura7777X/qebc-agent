# Windows 10/11 native acceptance

Since 1.3 the window program is `QENC.exe` (Rust, egui, DirectX 12) in place of the
two older window tools; the separate command-line decryptor from 1.1.0 is still shipped
as a second way to recover files. Every build runs QENC.exe on Windows Server 2022 and
2025 with a real mouse, keyboard and drag-and-drop (`desktop/e2e/run.ps1`), but that is
not a substitute for the checks below on an ordinary Windows 10/11 desktop.

1. On current Windows 10 and Windows 11 x64 with local NTFS, generate a key set
   using the window. Confirm four files, three distinct native hybrid private
   identities, and the displayed public-set fingerprint. Inspect ACLs with
   `icacls`; only the current user and SYSTEM should be granted access, without
   parent inheritance. New files must not permit other non-administrator users.
2. Import public.qpub into the Linux agent, check the same fingerprint, encrypt
   an empty file, a binary file and a 100 MiB+ file. Recover through AB, AC, BC and
   all three keys with both window and CLI; compare against independently trusted
   source hashes. Test paths containing Chinese text, spaces, UNC (if needed)
   and long path components within filesystem limits.
3. Test 100%, 150%, 200% DPI and moving the window between monitors. Drag files and
   folders from Explorer, paste a path copied with "Copy as path", check file pickers,
   removing a private key, progress, cancel and closing during an active
   operation. The window must stay responsive and clean up normal canceled work.
4. Corrupt the header MAC, substitute a wrapper from another file, delete each
   wrapper, edit authenticated context and append/truncate payload. No invalid
   result may be published. Header/context failures must create no plaintext
   temporary; later payload failures remove the protected temporary normally.
5. Verify refusal to overwrite existing targets, insufficient permissions, full
   disk, and refusal of filesystems/providers unable to verify the protected DACL.
   Forced termination may leave a protected temporary; this is not secure erase.
6. Run scripts/verify-windows.ps1 with Go 1.27.3+ and the source/vendor archive for
   the Windows filesystem tests and official-format core regression suite.

Wine 9 and Wine 11 in this cloud environment do not preserve SE_DACL_PROTECTED
(control read back 0x8004 rather than including 0x1000), even after an explicit
protected-DACL SetSecurityInfo request. The program fails closed before writing
sensitive bytes. Therefore Wine is used to check cryptographic byte compatibility,
negative header/context paths, extended path conversion and window startup, but
not as evidence of successful native protected-file generation/decryption.
No test-only ACL bypass exists in the shipped programs.

Publication update: [native Windows Server 2022 CI](https://github.com/sakura7777X/qebc-agent/actions/runs/40383944457) passed the full core,
format and NTFS filesystem tests and builds. Windows 10/11 desktop GUI, monitor
scaling and native dialog lifecycle remain separate acceptance items.
