#! /bin/sh -e

# SPDX-FileCopyrightText: 2026 numerimaid.com
# SPDX-License-Identifier: GPL-3.0-or-later

root=$(cd "$(dirname "$0")" && pwd)

. "$root/config-version.sh"
. "$root/config-build.sh"

team_id=$1
keychain=${2:?"$0 <team-id> <keychain-profile>"}

dir=$root/build/$version
archive=$dir/keymaster.xcarchive
app=$dir/export/keymaster.app

mkdir -p "$dir"

xcodebuild \
  -project keymaster.xcodeproj \
  -scheme keymaster \
  -archivePath "$archive" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team_id" \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$build" \
  archive

xcodebuild \
  -exportArchive \
  -archivePath "$archive" \
  -exportPath "$dir/export" \
  -exportOptionsPlist "$root/ExportOptions.plist" \
  -allowProvisioningUpdates

ditto -c -k --keepParent \
    "$app" \
    "$dir/notarization.zip"

xcrun notarytool submit \
    "$dir/notarization.zip" \
    --keychain-profile "$keychain" \
    --wait

xcrun stapler staple "$app"

build=$((build + 1))
echo "export build=$build" >"$root/config-build.sh"
