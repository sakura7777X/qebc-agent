#!/usr/bin/env python3
"""Benchmark Linux processes using PUBLIC test identities, never operational keys."""
from pathlib import Path
import hashlib,json,resource,subprocess,tempfile,time
root=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='qenc-benchmark-') as tmp:
    d=Path(tmp);source=d/'100MiB.bin'
    block=bytes(range(256))*4096
    with source.open('wb') as f:
        for _ in range(100): f.write(block)
    fixture=root/'internal/threshold/testdata'
    common=['--json']
    def run(args):
        start=time.monotonic()
        p=subprocess.run([str(a) for a in args],capture_output=True,text=True)
        elapsed=time.monotonic()-start
        if p.returncode: raise RuntimeError((p.returncode,p.stdout,p.stderr))
        assert json.loads(p.stdout)['ok']
        return elapsed
    enc=run([root/'dist/linux-x86_64/qenc-encrypt','encrypt','--input',source,'--output',d/'file.qage','--public-key',fixture/'public.qpub','--config-dir',d/'config',*common])
    dec=run([root/'target/qenc-decrypt-cli-native','--input',d/'file.qage','--output',d/'restored','--key',fixture/'A.txt','--key',fixture/'B.txt',*common])
    def digest(p):
        with p.open('rb') as f: return hashlib.file_digest(f,'sha256').digest()
    assert digest(source)==digest(d/'restored')
    print(json.dumps({'bytes':source.stat().st_size,'encrypt_seconds':round(enc,4),'encrypt_MiB_per_s':round(100/enc,2),'linux_core_decrypt_seconds':round(dec,4),'linux_core_decrypt_MiB_per_s':round(100/dec,2),'child_max_rss_KiB':resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss,'identical':True},indent=2))
