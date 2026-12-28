#! /bin/sh -e

# SPDX-FileCopyrightText: 2026 numerimaid.com
# SPDX-License-Identifier: GPL-3.0-or-later

root=$(cd "$(dirname "$0")" && pwd)

. "$root/config-version.sh"

dir=$root/build/$version

name=keymaster-$version-macos26+-universal
rm -f -r "$dir/$name"
mkdir "$dir/$name"
cp -a \
   "$dir/export/keymaster.app" \
   "$root/COPYING" \
   "$root"/*.md \
   "$root"/*.png \
   "$dir/$name"
ditto -c -k --keepParent --norsrc \
  "$dir/$name" \
  "$dir/$name.zip"
