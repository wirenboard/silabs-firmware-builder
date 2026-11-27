#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
source_tag=20250627
source_sha=6241e332f9e1c28e7458ee9fce80b29bcb4a3705
image_digest=sha256:3ece50d6be59c4ab918ec07bfdbf82e3b10c8b002f43063e0c058545f0afac1c
out=$(realpath -m "${1:-dist}")
mkdir -p "$out" "$work/src"
if [[ -n ${WB_LOCAL_SOURCE_CHECKOUT:-} ]]; then
  git -C "$work/src" init -q
  git -C "$work/src" fetch --depth=1 "$WB_LOCAL_SOURCE_CHECKOUT" "$source_sha"
  test "$(git -C "$work/src" rev-parse FETCH_HEAD)" = "$source_sha"
  git -C "$work/src" checkout --detach FETCH_HEAD
else
  git -C "$work/src" init -q
  git -C "$work/src" fetch --depth=1 https://github.com/darkxst/silabs-firmware-builder.git "$source_sha"
  test "$(git -C "$work/src" rev-parse FETCH_HEAD)" = "$source_sha"
  git -C "$work/src" checkout --detach FETCH_HEAD
fi
root=${WB_LOCAL_TOOLROOT:-$work/tools}
if [[ -z ${WB_LOCAL_TOOLROOT:-} ]]; then
  python3 "$here/mg21-oci-extract.py" "darkxst/$image_digest" "$root"
fi
bash "$here/mg21-build-803.sh" "$root" "$work/src" 4
file=wb-EFR32MG21A020F1024IM32-B_zigbee_ncp_8.0.3.0_sw_flow_115200.gbl
src="$work/src/outputs/mg21-1024-pa4tx-pa3rx_8.0.3.0_sw_flow_115200.gbl"
test -s "$src"
export QT_QPA_PLATFORM=offscreen
"$root/opt/commander/commander" gbl parse "$src" --app "$work/app.s37" --metadata "$work/metadata.bin"
test -s "$work/app.s37"
header="$work/src/build/mg21-1024-pa4tx-pa3rx/config/sl_iostream_usart_vcom_config.h"
python3 - "$header" <<'PY'
import re,sys
from pathlib import Path
s=Path(sys.argv[1]).read_text()
for name,value in {'TX_PORT':'gpioPortA','RX_PORT':'gpioPortA','TX_PIN':'4','RX_PIN':'3','BAUDRATE':'115200','FLOW_CONTROL_TYPE':'uartFlowControlSoftware'}.items():
    assert re.search(r'^\s*#define\s+SL_IOSTREAM_USART_VCOM_'+name+r'\s+\(?'+value+r'\b',s,re.M), name
PY
cp -- "$src" "$out/$file"
python3 - "$out" "$file" "$source_tag" "$source_sha" "$image_digest" "${WB_LOCAL_TOOLROOT:+local}" <<'PY'
import hashlib,json,sys
from pathlib import Path
out=Path(sys.argv[1]); name,tag,commit,digest,local=sys.argv[2:]
hash=hashlib.sha256((out/name).read_bytes()).hexdigest()
(out/'SHA256SUMS').write_text(f'{hash}  {name}\n')
(out/'build-manifest.json').write_text(json.dumps(dict(asset=name,sha256=hash,device='EFR32MG21A020F1024IM32',target_part='EFR32MG21A020F1024IM32-B',emberznet='8.0.3.0',sdk='2024.6.3',gcc='12.2.rel1',tx='PA04',rx='PA03',baudrate=115200,flow_control='software',source_tag=tag,source_sha=commit,reference_oci_digest=digest,tools_origin='local_override' if local else 'pinned_oci',checks=['commander_gbl_parse','generated_uart_config']),indent=2)+'\n')
PY
(cd "$out"; sha256sum -c SHA256SUMS)
