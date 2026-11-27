import concurrent.futures,hashlib,json,urllib.request as u, sys

def verified(raw, expected):
    actual = 'sha256:' + hashlib.sha256(raw).hexdigest()
    if actual != expected:
        raise ValueError(f'OCI digest mismatch: expected {expected}, got {actual}')
    return json.loads(raw)
from functools import cache
@cache
def auth(owner):
    return json.load(u.urlopen(f'https://ghcr.io/token?service=ghcr.io&scope=repository:{owner}/silabs-firmware-builder:pull',timeout=20))['token']
accept=', '.join(['application/vnd.oci.image.index.v1+json','application/vnd.oci.image.manifest.v1+json','application/vnd.docker.distribution.manifest.list.v2+json','application/vnd.docker.distribution.manifest.v2+json'])
def get(owner,path):
    return u.urlopen(u.Request(f'https://ghcr.io/v2/{owner}/silabs-firmware-builder/{path}',headers={'Authorization':'Bearer '+auth(owner),'Accept':accept}),timeout=45)
def inspect(owner,tag):
    with get(owner,'manifests/'+tag) as r:
        outer=r.headers['Docker-Content-Digest']; m=verified(r.read(), tag if tag.startswith('sha256:') else outer)
        if tag.startswith('sha256:') and outer != tag:
            raise ValueError('registry returned unexpected manifest digest')
    platforms=[]
    inner=outer
    if 'manifests' in m:
        platforms=[a.get('platform') for a in m['manifests']]; inner=next(a['digest'] for a in m['manifests'] if a.get('platform',{}).get('architecture')=='amd64')
        with get(owner,'manifests/'+inner) as r:
            m=verified(r.read(), inner)
    config=m['config']['digest']
    with get(owner,'blobs/'+config) as r:
        c=verified(r.read(), config)
    hist=[h['created_by'] for h in c['history'] if not h.get('empty_layer')]
    layers=[{**l,'created_by':h} for l,h in zip(m['layers'],hist,strict=True)]
    return dict(owner=owner,tag=tag,outer=outer,inner=inner,platforms=platforms,arch=c['architecture'],layers=layers,config=c['config'])
if __name__=='__main__':
    dirs=sys.argv[1:] or ['darkxst/4.4.6','darkxst/4.4.5','darkxst/2b72b259200977ac','nerivec/ab2173a85967d681','nabucasa/main']
    def safe(s):
        try: return inspect(*s.split('/'))
        except Exception as e: return {'tag':s,'error':repr(e)}
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
        print(json.dumps(list(ex.map(safe,dirs)),indent=2))
