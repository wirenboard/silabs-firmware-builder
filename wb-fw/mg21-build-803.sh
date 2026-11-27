#!/usr/bin/env bash
# EFR32MG21A020F1024IM32, USART0, software flow; select TX from MCU perspective.
set -euo pipefail
root=$(realpath "${1:?toolchain root}")
checkout=$(realpath "${2:?darkxst checkout at tag 20250627}")
tx=${3:?MG21 TX pin number: 3 or 4}
case "$tx" in 3) rx=4;; 4) rx=3;; *) exit 2;; esac
ctune=${4:-}
sdk="$root/simplicity_sdk_2024.6.3"
gcc="$root/opt/arm-gnu-toolchain-12.2.rel1-x86_64-arm-none-eabi"
if ! command -v java >/dev/null; then
    export JAVA_HOME="$root/usr/lib/jvm/java-21-openjdk-amd64"
    python3 - "$root" "$JAVA_HOME" <<'PY'
from pathlib import Path
from sys import argv
root, jvm = map(Path, argv[1:])
for link in jvm.rglob('*'):
    if link.is_symlink() and (dest := link.readlink()).is_absolute():
        local = root.joinpath(*dest.parts[1:])
        if local.exists():
            link.unlink()
            link.symlink_to(local)
PY
    export PATH="$JAVA_HOME/bin:$PATH"
fi
export PATH="$root/opt/slc_cli:$root/opt/commander:$gcc/bin:$PATH"
export STUDIO_ADAPTER_PACK_PATH="$root/opt/zap"
export QT_QPA_PLATFORM=offscreen
# The relocatable SLC/JEP runtime can omit its own adapter's site-packages.
python3 - "$root" <<'PY'
from pathlib import Path
from sys import argv
cli = Path(argv[1]) / 'opt/slc_cli/bin/slc-cli'
site = cli / 'developer/adapter_packs/python/lib/python3.10/site-packages'
assert (site / 'jinja2/__init__.py').is_file()
(script,) = cli.glob('plugins/com.silabs.ss.framework.project.generator.template_*/script/jinja_uc_interface.py')
s = script.read_text()
if 'sys.path.insert' not in s:
    # JEP evaluates the script through a temporary file; don't use __file__ for this path.
    assert s.count('import jinja2') == 1
    script.write_text(s.replace('import jinja2', f'import sys\nsys.path.insert(0, {str(site)!r})\nimport jinja2'))
PY
cd "$checkout"
name="mg21-1024-pa${tx}tx-pa${rx}rx"
manifest="$name.yaml"
python3 - "$manifest" "$tx" "$rx" "$ctune" <<'PY'
from ruamel.yaml import YAML
from pathlib import Path
import sys
name, tx, rx, ctune = sys.argv[1:]
y = YAML()
m = y.load(Path('manifests/smlight/slzb06m_zigbee_ncp.yaml'))
m['name'] = 'MG21 1024 Zigbee NCP'
m['device'] = 'EFR32MG21A020F1024IM32'
for direction, pin in [('TX',tx),('RX',rx)]:
    m['c_defines'][f'SL_IOSTREAM_USART_VCOM_{direction}_PORT'] = 'gpioPortA'
    m['c_defines'][f'SL_IOSTREAM_USART_VCOM_{direction}_PIN'] = int(pin)
if ctune:
    m['c_defines']['SL_CLOCK_MANAGER_HFXO_CTUNE'] = int(ctune,0)
else:
    del m['c_defines']['SL_CLOCK_MANAGER_HFXO_CTUNE']  # use generated SDK default, not SLZB's board value
with Path(name).open('w') as f:
    y.dump(m,f)
PY
slc signature trust --sdk "$sdk"
python3 tools/build_project.py --manifest "$manifest" --sdk "$sdk" --toolchain "$gcc" \
  --build-dir "build/$name" --no-clean-build-dir --output-dir outputs --output gbl --output hex --output out
sha256sum outputs/"${name}"_*
