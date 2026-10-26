# Public test fixture — never use these identities for real data

A.txt, B.txt and C.txt contain intentionally public hybrid private identities.
The reference.qage file is a frozen Linux-produced ciphertext for plaintext.bin.
The normal test suite decrypts it through all three pairs on both platforms and
checks the canonical public-set fingerprint in fingerprint.txt. This proves
cross-platform byte compatibility, not independent cryptographic review.

The reference producer used the official age library through the application.
Independent upstream KEM/HPKE and age format vectors remain in the upstream tests;
this fixture is not described as an independently implemented cryptographic vector.
