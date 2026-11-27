#!/usr/bin/env python3
"""Download and verify only the needed public OCI layers, then unpack without root."""
import concurrent.futures as cf
import hashlib, importlib.util, json, pathlib, subprocess, sys, time
HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('oci', HERE / 'mg21-oci-inspect.py')
oci = importlib.util.module_from_spec(spec)
spec.loader.exec_module(oci)
owner, ref = sys.argv[1].split('/', 1)
root = pathlib.Path(sys.argv[2]).resolve()
root.mkdir(exist_ok=True, parents=True)
cache = root / 'blobs'
cache.mkdir(exist_ok=True)
meta = oci.inspect(owner, ref)
print(meta['outer'], meta['inner'], meta['arch'], flush=True)
assert meta['arch'] == 'amd64'
# This extractor is for the inspected darkxst/Nerivec Dockerfiles, not arbitrary images.
selected = []
for layer in meta['layers']:
    cmd = layer['created_by']
    if cmd.startswith('RUN ') and any(s in cmd for s in ('SimplicityCommander-Linux.zip','slc_cli_linux.zip','arm-gnu-toolchain-','git clone --depth 1','simplicity_sdk_', 'zap-linux-x64.zip','jdk-21.0.2', 'openjdk-21-jre-headless','default-jre-headless')) and 'slc configuration' not in cmd:
        selected.append(layer)
print('Fetch', sum(x['size'] for x in selected), 'bytes', flush=True)
def fetch(layer):
    hexhash=layer['digest'].split(':',1)[1]
    f=cache / (hexhash + '.tar.gz')
    for attempt in range(3):
        if f.exists() and f.stat().st_size == layer['size']:
            with f.open('rb') as src:
                if hashlib.file_digest(src, 'sha256').hexdigest() == hexhash: return f
        tmp = f.with_suffix('.part')
        try:
            total = layer['size']
            with tmp.open('ab') as w:
                off = w.tell()
                while off < total:
                    end = min(off + (16<<20), total) - 1
                    req = oci.u.Request(f'https://ghcr.io/v2/{owner}/silabs-firmware-builder/blobs/{layer["digest"]}', headers={'Authorization':'Bearer '+oci.auth(owner),'Range':f'bytes={off}-{end}'})
                    with oci.u.urlopen(req,timeout=45) as r:
                        assert r.status == 206 and r.headers['Content-Range'] == f'bytes {off}-{end}/{total}'
                        data = r.read()
                    assert len(data) == end-off+1
                    w.write(data); off += len(data)
            with tmp.open('rb') as src:
                if hashlib.file_digest(src,'sha256').hexdigest() != hexhash:
                    tmp.unlink()
                    raise AssertionError(f)
            tmp.replace(f)
            print('Verified', f.name, layer['size'], flush=True)
            return f
        except (OSError, AssertionError) as e:
            print('Fetch retry', hexhash, repr(e), flush=True)
            if attempt == 2: raise
            time.sleep(2)
def install(job):
    layer, f = job
    cmd = layer['created_by']
    tar_cmd = ['tar','-xzf',str(f),'-C',str(root),'--no-same-owner','--no-same-permissions']
    if 'apt-get install' in cmd:
        tar_cmd += ['--wildcards','--no-anchored','usr/lib/jvm/*','usr/share/java/*','etc/java-*-openjdk/*']
    else:
        prefix = subprocess.check_output(['tar','-tzf',str(f)], text=True).splitlines()[0].removeprefix('./')
        assert prefix.startswith(('opt/','gecko_sdk','simplicity_sdk','./')) or prefix == '', prefix
    subprocess.run(tar_cmd,check=True)
    print('Unpacked', layer['digest'], flush=True)
with cf.ThreadPoolExecutor(max_workers=6) as ex:
    futures=[ex.submit(fetch, layer) for layer in selected]
    for layer, future in zip(selected, futures, strict=True):
        install((layer, future.result()))
