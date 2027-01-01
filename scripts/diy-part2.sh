#!/bin/sh
set -e
F=feeds/packages/libs/libffi/Makefile
[ -f "$F" ] || { echo "libffi Makefile not found"; exit 1; }
python3 - "$F" <<'PY'
import sys,re
p=sys.argv[1]; t=open(p).read()
new='''define Build/InstallDev
\t$(INSTALL_DIR) $(1)/usr/lib/pkgconfig
\t$(CP) $(PKG_INSTALL_DIR)/usr/lib/libffi.{so*,a,la} $(1)/usr/lib/
\t$(CP) $(PKG_INSTALL_DIR)/usr/lib/pkgconfig/* $(1)/usr/lib/pkgconfig/
\t$(SED) 's,includedir=.*,includedir=$$$${prefix}/include,' $(1)/usr/lib/pkgconfig/libffi.pc
\t$(INSTALL_DIR) $(1)/usr/include
\t$(CP) $(PKG_INSTALL_DIR)/usr/include/*.h $(1)/usr/include/ 2>/dev/null || true
\tfind $(PKG_BUILD_DIR) $(PKG_INSTALL_DIR) -name 'fficonfig.h' -exec cp -fp {} $(1)/usr/include/ \\; 2>/dev/null || true
\tfind $(PKG_BUILD_DIR) $(PKG_INSTALL_DIR) -name 'ffi.h' -exec cp -fp {} $(1)/usr/include/ \\; 2>/dev/null || true
endef'''
t2=re.sub(r'define Build/InstallDev.*?endef', new, t, flags=re.S)
assert t2!=t, 'InstallDev not replaced'
open(p,'w').write(t2); print('libffi InstallDev replaced')
PY
grep -q 'fficonfig' "$F" || { echo "patch verify failed"; exit 1; }
