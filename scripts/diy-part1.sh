#!/bin/sh
# Add OpenClash feed only if luci feed lacks it (checked after feeds update in workflow diy hook order; safe: duplicate avoided by grep)
grep -qi openclash feeds.conf.default || echo 'src-git openclash https://github.com/vernesong/OpenClash.git' >> feeds.conf.default
