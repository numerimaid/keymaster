#! /bin/sh -e

root=$(cd "$(dirname "$0")" && pwd)

. "$root/config-version.sh"
. "$root/config-build.sh"

team_id=${1:?"$0 <team-id>"}

dir=$root/build/$version
archive=$dir/keymaster.xcarchive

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

