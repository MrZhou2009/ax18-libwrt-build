#!/bin/sh
set -e
# Fix libffi InstallDev: fficoconfig.h glob path does not match build layout
F=feeds/packages/libs/libffi/Makefile
if [ -f "$F" ]; then
  python3 - "$F" <<'PY'
import sys,re
p=sys.argv[1]; t=open(p).read()
t=re.sub(r'.*fficonfig\.h.*\n', '\tfind $(PKG_BUILD_DIR) -name fficoconfig.h -exec cp -fpR {} $(1)/usr/include/ \\;\n', t)
open(p,'w').write(t)
print('patched libffi')
PY
fi
grep -q 'find $(PKG_BUILD_DIR) -name fficoconfig' "$F" || { echo "libffi patch failed"; exit 1; }
