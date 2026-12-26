# This script requires create-dmg to be installed from https://github.com/sindresorhus/create-dmg
unset CDPATH
BUILD_CONFIG=$1

fail()
{
	echo "$1" 1>&2
	exit 1
}

if [ "$BUILD_CONFIG" != "Debug" ] && [ "$BUILD_CONFIG" != "Release" ]; then
  fail "Invalid build configuration - expected 'Debug' or 'Release'"
fi

BUILD_ROOT=$PWD/build
SOURCE_ROOT=$PWD
BUILD_FOLDER=$BUILD_ROOT/build-$BUILD_CONFIG
INSTALLER_FOLDER=$BUILD_ROOT/installer-$BUILD_CONFIG

if [ -n "$CI_VERSION" ]; then
  VERSION=$CI_VERSION
else
  VERSION=$(cat "$SOURCE_ROOT/app/version.txt") || fail "Cannot read version"
fi

if [ "$SIGNING_PROVIDER_SHORTNAME" == "" ]; then
  SIGNING_PROVIDER_SHORTNAME=$SIGNING_IDENTITY
fi
if [ "$SIGNING_IDENTITY" == "" ]; then
  SIGNING_IDENTITY=$SIGNING_PROVIDER_SHORTNAME
fi

[ "$SIGNING_IDENTITY" == "" ] || git diff-index --quiet HEAD -- || fail "Signed release builds must not have unstaged changes!"

[[ ! -L "$BUILD_ROOT" ]] || fail "Refusing to clean a symlinked build root"
echo Updating dependencies
for delay in 0 5 15; do
  sleep "$delay"
  python3 "$SOURCE_ROOT/setup-deps.py" && break
  [ "$delay" != 15 ] || fail "Dependency setup failed!"
done

echo Cleaning output directories
rm -rf -- "$BUILD_FOLDER" "$INSTALLER_FOLDER" || fail "Cannot clean output directories"
mkdir -p "$BUILD_FOLDER" "$INSTALLER_FOLDER" || fail "Cannot create output directories"

# Enable LTO for official builds
export CFLAGS=-flto=thin
export CXXFLAGS=-flto=thin
export LDFLAGS=-flto=thin

echo Configuring the project
pushd "$BUILD_FOLDER" || fail "Cannot enter build directory"
qmake_args=()
if [ "$KEYBOARD_PORTABLE" = 1 ]; then
  qmake_args+=(CONFIG+=keyboard_portable)
fi
qmake "$SOURCE_ROOT/moonlight-qt.pro" QMAKE_APPLE_DEVICE_ARCHS="x86_64 arm64" "${qmake_args[@]}" || fail "Qmake failed!"
popd

echo Compiling Moonlight in $BUILD_CONFIG configuration
pushd "$BUILD_FOLDER" || fail "Cannot enter build directory"
make -j$(sysctl -n hw.logicalcpu) $(echo "$BUILD_CONFIG" | tr '[:upper:]' '[:lower:]') || fail "Make failed!"
popd

echo Saving dSYM file
pushd "$BUILD_FOLDER" || fail "Cannot enter build directory"
dsymutil app/Moonlight.app/Contents/MacOS/Moonlight -o "Moonlight-$VERSION.dsym" || fail "dSYM creation failed!"
cp -R "Moonlight-$VERSION.dsym" "$INSTALLER_FOLDER" || fail "dSYM copy failed!"
popd

echo Creating app bundle
EXTRA_ARGS=
if [ "$BUILD_CONFIG" == "Debug" ]; then EXTRA_ARGS="$EXTRA_ARGS -use-debug-libs"; fi
# Sign only after all nested code and the launchd plist are in place.
EXTRA_ARGS="$EXTRA_ARGS -no-codesign"
echo Extra deployment arguments: $EXTRA_ARGS
APP="$BUILD_FOLDER/app/Moonlight.app"
macdeployqt "$APP" $EXTRA_ARGS -qmldir="$SOURCE_ROOT/app/gui" -appstore-compliant || fail "macdeployqt failed!"

echo Removing dSYM files from app bundle
find "$APP" -name '*.dSYM' -prune -exec rm -rf -- {} + || fail "Cannot remove dSYM files"

HELPER_ID=io.github.gitgen-d.moonlight.keyboard
HELPER="$APP/Contents/Library/LaunchServices/$HELPER_ID"
bash "$SOURCE_ROOT/scripts/build-keyboard-helper.sh" "$APP" || fail "Keyboard helper build failed!"

echo Signing nested code and app bundle
(
  set -eo pipefail
  if [ -n "$SIGNING_IDENTITY" ]; then
    signing=(--options runtime --timestamp --sign "$SIGNING_IDENTITY")
  else
    echo "Ad-hoc signature (no privileged access, Developer ID or notarization)"
    signing=(--sign -)
  fi
  # Sign innermost code first, including Moonlight's non-Qt libraries.
  find "$APP/Contents" -depth \( -type f -name '*.dylib' -o -type d -name '*.framework' \) -print0 |
    while IFS= read -r -d '' item; do
      codesign --force "${signing[@]}" "$item" || exit 1
    done || exit 1
  codesign --force "${signing[@]}" --identifier "$HELPER_ID" "$HELPER" || exit 1
  codesign --force "${signing[@]}" "$APP" || exit 1
  codesign --verify --deep --strict --all-architectures "$APP" || exit 1
  issuer=""
  if [ -n "$SIGNING_IDENTITY" ]; then
    team=$(codesign --display --verbose=4 "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    [[ $team =~ ^[A-Z0-9]{10}$ ]] || exit 1
    issuer="anchor apple generic and certificate leaf[subject.OU] = \"$team\" and "
  fi
  codesign --verify --strict --all-architectures -R "=${issuer}identifier \"$HELPER_ID\"" "$HELPER" || exit 1
  codesign --verify --strict --all-architectures -R "=${issuer}identifier \"com.moonlight-stream.Moonlight\"" "$APP" || exit 1
) || fail "Bundle signing or verification failed!"

echo Creating DMG
if [ "$SIGNING_IDENTITY" != "" ]; then
  create-dmg "$APP" "$INSTALLER_FOLDER" --identity="$SIGNING_IDENTITY" --no-version-in-filename || fail "create-dmg failed!"
else
  create-dmg "$APP" "$INSTALLER_FOLDER" --no-version-in-filename
  case $? in
    0) ;;
    2) ;;
    *) fail "create-dmg failed!";;
  esac
fi

if [ "$NOTARY_KEYCHAIN_PROFILE" != "" ]; then
  echo Uploading to App Notary service
  xcrun notarytool submit --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait "$INSTALLER_FOLDER/Moonlight.dmg" || fail "Notary submission failed"

  echo Stapling notary ticket to DMG
  xcrun stapler staple -v "$INSTALLER_FOLDER/Moonlight.dmg" || fail "Notary ticket stapling failed!"
fi

mv "$INSTALLER_FOLDER/Moonlight.dmg" "$INSTALLER_FOLDER/Moonlight-$VERSION.dmg" || fail "DMG rename failed!"
echo Build successful
