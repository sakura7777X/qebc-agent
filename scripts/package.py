#!/usr/bin/env python3
"""Package a clean, committed tree plus compiled programs and Git bundle."""
from pathlib import Path
import hashlib,re,subprocess,tarfile,zipfile
ROOT=Path(__file__).resolve().parents[1]
DIST=ROOT/'dist'
def git(*args):return subprocess.check_output(['git',*args],cwd=ROOT)
if git('status','--porcelain').strip():raise SystemExit('Commit source changes before packaging.')
commit=git('rev-parse','HEAD').decode().strip()
version=re.search(r'(?m)^var Version = "([0-9]+\.[0-9]+\.[0-9]+)"$',(ROOT/'internal/appcli/cli.go').read_text()).group(1)
stem='qenc-public-'+version
tracked=[Path(p.decode()) for p in git('ls-files','-z').split(b'\0') if p]
DIST.mkdir(exist_ok=True)
bundle=DIST/(stem+'.bundle')
subprocess.run(['git','bundle','create',str(bundle),'--all'],cwd=ROOT,check=True)
subprocess.run(['git','bundle','verify',str(bundle)],cwd=ROOT,check=True,stdout=subprocess.DEVNULL)
linux_binaries=[Path('dist/linux-x86_64')/n for n in ['qenc-encrypt','qenc-decrypt-cli']]
windows_binaries=[Path('dist/windows-x64')/n for n in ['qenc-keygen.exe','qenc-decrypt.exe','qenc-decrypt-cli.exe']]
binaries=linux_binaries+windows_binaries
for p in binaries:assert (ROOT/p).stat().st_size>100_000,p
outputs=[]
def archive(name,mapping,prefix):
 output=DIST/name
 with zipfile.ZipFile(output,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
  manifest=[]
  for disk,relative in sorted(mapping,key=lambda item:str(item[1])):
   b=disk.read_bytes();z.write(disk,prefix+relative.as_posix());manifest.append(hashlib.sha256(b).hexdigest()+'  '+relative.as_posix()+'\n')
  z.writestr(prefix+'MANIFEST.sha256',''.join(manifest))
  z.writestr(prefix+'SOURCE_COMMIT.txt',commit+'\n')
 with zipfile.ZipFile(output) as z:
  assert z.testzip() is None
  for disk,relative in mapping:assert z.read(prefix+relative.as_posix())==disk.read_bytes(),relative
 outputs.append(output)
common=[Path(n) for n in ['README.md','BUILD_REPORT.md','LICENSE','THIRD_PARTY_LICENSES.txt','docs/FORMAT.md','docs/SECURITY_REVIEW.md','docs/LINUX_DECRYPT.md','docs/AGENT_BACKUP.md','docs/RELEASE_1.1.0.md']]
archive(stem+'-source.zip',[(ROOT/p,p) for p in tracked],'qenc-public/')
archive(stem+'-windows-x64.zip',[(ROOT/p,Path(p.name)) for p in windows_binaries]+[(ROOT/p,p) for p in common+[Path('docs/WINDOWS_ACCEPTANCE.md')]],'qenc-public-windows-x64/')
archive(stem+'-complete.zip',[(ROOT/p,p) for p in tracked+binaries+[bundle.relative_to(ROOT)]],'qenc-public/')
linux=DIST/(stem+'-linux-x86_64.tar.gz')
with tarfile.open(linux,'w:gz') as t:
 for p in [*linux_binaries,*common]:
  arc=Path('qenc-public-linux-x86_64')/(Path(p.name) if p in linux_binaries else p)
  t.add(ROOT/p,arcname=arc.as_posix(),recursive=False)
with tarfile.open(linux) as t:
 for p in linux_binaries:
  f=t.extractfile('qenc-public-linux-x86_64/'+p.name);assert f.read()==(ROOT/p).read_bytes()
outputs.extend([linux,bundle])
(DIST/'SHA256SUMS.txt').write_text(''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.relative_to(DIST).as_posix()+'\n' for p in [*outputs,*[ROOT/p for p in binaries]]))
for p in outputs:print(p.name,format(p.stat().st_size,','),'bytes, verified')
print('Source commit:',commit)
