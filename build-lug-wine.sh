#!/usr/bin/env bash

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WINE_TKG_SRC="$SCRIPT_DIR/wine-tkg-git"
PATCHES_DIR="$SCRIPT_DIR/patches/wine"
CUSTOM_PATCHES_DIR="$SCRIPT_DIR/custom-patches/wine"
VKD3D_PROTON_SRC="$SCRIPT_DIR/vkd3d-proton"
VKD3D_PROTON_VERSION="${VKD3D_PROTON_VERSION:-v3.0.1}"
TMP_BUILD_DIR="$SCRIPT_DIR/wine-tkg-build-tmp-$(mktemp -u XXXXXX)"

######### error codes ################################################
invalid_args=-1


######## environment #################################################
preset="default"
wine_version=""
lug_rev="-1"

vkd3d_build_dir="$SCRIPT_DIR/vkd3d-proton/build/vkd3d-proton-master"

patches=("10.2+_eac_fix"
         "eac_locale"
         "dummy_dlls"
         "enables_dxvk-nvapi"
         "nvngx_dlls"
         "cache-committed-size"
         "silence-sc-unsupported-os"
         "hidewineexports"
         "eac_60101_timeout"
         "append_cmd"
         "sc_gpumem"
         "0001-wineopenxr_add"
         "0002-wineopenxr_enable"
         "disable_syscall_dispatch"
         "systray-title"
         "win32u-findwinevkcreateinfo"
         "printkey_wld"
         "winewayland-prefer-relative-pointer"
         "winewayland-guess-primary-output"
         "winewayland-fullscreen-idle-inhibit"
         "winewayland-systray"
         "winewayland-disable-ime"
         "winewayland-focus-desktop"
)

cleanup() {
  rm -rf "$TMP_BUILD_DIR"
  echo "Cleaned up temporary build directory."
}
trap cleanup EXIT

parse_adhoc() {
  IFS=',' read -r -a adhoc <<< "$1"
  patches+=("${adhoc[@]}")
}

verify_host_headers() {
  if command -v pkg-config >/dev/null 2>&1; then
    local missing_pc=()
    for mod in x11 xext xcomposite xrender xfixes xrandr xinerama xcursor xi vulkan wayland-client xkbcommon gstreamer-1.0 libpulse alsa; do
      if ! pkg-config --exists "$mod" 2>/dev/null; then
        missing_pc+=("$mod")
      fi
    done
    if [ "${#missing_pc[@]}" -gt 0 ]; then
      echo "ERROR: Missing required development pkg-config modules: ${missing_pc[*]}" >&2
      echo "       Ensure libxcomposite-dev, libxrender-dev, libxfixes-dev, libpulse-dev, libasound2-dev, and X11/Vulkan/Wayland/GStreamer dev headers are installed before building." >&2
      exit 1
    fi
  fi
}

ensure_vkd3d_proton() {
  if [ -f "$vkd3d_build_dir/x64/d3d12.dll" ] && [ -f "$vkd3d_build_dir/x86/d3d12.dll" ]; then
    echo "Using existing vkd3d-proton build at $vkd3d_build_dir"
    return 0
  fi

  echo "vkd3d-proton build not found at $vkd3d_build_dir; building vkd3d-proton ($VKD3D_PROTON_VERSION)..."
  if [ ! -d "$VKD3D_PROTON_SRC/.git" ]; then
    git clone --depth 1 --recursive --branch "$VKD3D_PROTON_VERSION" \
      https://github.com/HansKristian-Work/vkd3d-proton.git "$VKD3D_PROTON_SRC"
  fi

  if [ -f "$VKD3D_PROTON_SRC/libs/vkd3d-common/platform.c" ]; then
    sed -i 's/PATHCCH_NONE/0/g' "$VKD3D_PROTON_SRC/libs/vkd3d-common/platform.c"
  fi

  (
    cd "$VKD3D_PROTON_SRC"
    ./package-release.sh master build --no-package
  )
  echo "vkd3d-proton ($VKD3D_PROTON_VERSION) built successfully at $vkd3d_build_dir"
}

override_to_vkd3d_proton() {
  ensure_vkd3d_proton
  if [ -d "$vkd3d_build_dir" ]; then
    built_dir="$(find ./non-makepkg-builds -maxdepth 1 -type d -name 'wine-*' -printf '%f\n' | head -n1)"
    if [[ -z "$built_dir" ]]; then
      echo "No build directory found in non-makepkg-builds/"
      exit 1
    fi

    for f in "$vkd3d_build_dir"/x64/*; do
      ./non-makepkg-builds/"$built_dir"/bin/winebuild "$f" --builtin
    done

    for f in "$vkd3d_build_dir"/x86/*; do
      ./non-makepkg-builds/"$built_dir"/bin/winebuild "$f" --builtin
    done

    cp "$vkd3d_build_dir"/x64/* "./non-makepkg-builds/$built_dir/lib/wine/x86_64-windows/"
    cp "$vkd3d_build_dir"/x86/* "./non-makepkg-builds/$built_dir/lib/wine/i386-windows/"
  else
    echo "No vkd3d_build_dir found"
  fi
}

# prepare preset
prepare_preset() {
  case "$preset" in
    default)
      export config="lug-wine-tkg-default.cfg"
      ;;
    staging-default)
      export config="lug-wine-tkg-staging-default.cfg"
      ;;
    staging-wayland)
      export config="lug-wine-tkg-staging-wayland.cfg"
      parse_adhoc "default-to-wayland"
      ;;
    wayland)
      export config="lug-wine-tkg-wayland.cfg"
      parse_adhoc "default-to-wayland"
      ;;
    *)
      echo "Usage: $0 {default|staging-default|staging-wayland|wayland} [build args...]"
      exit $invalid_args
      ;;
  esac

  cp -a "$WINE_TKG_SRC/wine-tkg-git" "$TMP_BUILD_DIR/"
  echo "Created temporary build directory: $TMP_BUILD_DIR"

  cp "./config/$config" "$TMP_BUILD_DIR"

  cd "$TMP_BUILD_DIR"

  mkdir -p ./wine-tkg-userpatches
  for file in "${patches[@]}"; do
    if [ -f "$CUSTOM_PATCHES_DIR/$file.patch" ]; then
      cp "$CUSTOM_PATCHES_DIR/$file.patch" "./wine-tkg-userpatches/${file}.mypatch"
      echo "Applied custom override patch: custom-patches/wine/${file}.patch"
    else
      cp "$PATCHES_DIR/$file.patch" "./wine-tkg-userpatches/${file}.mypatch"
    fi
  done

  if [ -d "$CUSTOM_PATCHES_DIR" ]; then
    shopt -s nullglob
    for custom_patch in "$CUSTOM_PATCHES_DIR"/*.patch; do
      custom_name="$(basename "$custom_patch" .patch)"
      if [ ! -f "./wine-tkg-userpatches/${custom_name}.mypatch" ]; then
        cp "$custom_patch" "./wine-tkg-userpatches/${custom_name}.mypatch"
        echo "Added custom patch: custom-patches/wine/${custom_name}.patch"
      fi
    done
    shopt -u nullglob
  fi

  echo "Copied LUG and custom patches to ./wine-tkg-userpatches/"

  if [ -n "$wine_version" ]; then
    sed -i "s/staging_version=\"\"/staging_version=\"v$wine_version\"/" "$TMP_BUILD_DIR/$config"
    sed -i "s/plain_version=\"\"/plain_version=\"wine-$wine_version\"/" "$TMP_BUILD_DIR/$config"
  fi
}

build_lug_wine() {
  yes|./non-makepkg-build.sh --config "$TMP_BUILD_DIR/$config" "$@"
  echo "Build completed successfully."
}

post_build_add_overrides() {
  override_to_vkd3d_proton
}

package_artifact() {
  echo "Packaging build artifact..."
  local workdir lug_name archive_path
  local built_dir
  built_dir="$(find ./non-makepkg-builds -maxdepth 1 -type d -name 'wine-*' -printf '%f\n' | head -n1)"
  if [[ -z "$built_dir" ]]; then
    echo "No build directory found in non-makepkg-builds/"
    exit 1
  fi
  lug_name="lug-$(echo "$built_dir" | cut -d. -f1-2)${lug_rev}"
  archive_path="/tmp/lug-wine-tkg/${lug_name}.tar.gz"
  mkdir -p "$(dirname "$archive_path")"
  mv "./non-makepkg-builds/$built_dir" "./non-makepkg-builds/$lug_name"
  tar --remove-files -czf "$archive_path" -C "./non-makepkg-builds" "$lug_name"
  mkdir -p "$SCRIPT_DIR/output"
  mv "$archive_path" "$SCRIPT_DIR/output/"
  echo "Build artifact collected in $SCRIPT_DIR/output/${lug_name}.tar.gz"
}

usage() {
  printf "Linux Users Group Wine Build Script\n
Usage: ./build-lug-wine <options>
./build-lug-wine -p default -v 10.23 -r 1 -a default-to-wayland
  -h, --help                    Display this help message and exit
  -v, --version                 Wine version to build e.g. "10.23" (default: latest git)
  -a, --adhoc                   Comma-separated list of adhoc patches to apply
  -p, --preset                  Select a preset configuration (default|staging-default)
  -o, --output                  Output directory for the build artifact (default: ./output)
  -r, --revision                Revision number for the build (default: 1)
  -d, --vkd3d-proton-dir        Location of vkd3d-proton to apply
"
}

# MARK: Cmdline arguments
# If invoked with command line arguments, process them and exit
if [ "$#" -gt 0 ]; then
    while [ "$#" -gt 0 ]
    do
        case "$1" in
            --help | -h )
                usage
                exit 0
                ;;
            --preset | -p )
                preset="$2"
                shift
                ;;
            --version | -v )
                wine_version="$2"
                shift
                ;;
            --revision | -r )
                lug_rev="-${2:-1}"
                shift
                ;;
            --adhoc | -a )
                parse_adhoc "$2"
                shift
                ;;
            --vkd3d-proton-dir | -d )
                vkd3d_build_dir="$(realpath "$2")"
                shift
                ;;
            * )
                printf "%s: Invalid option '%s'\n" "$0" "$1"
                usage
                exit 0
                ;;
        esac
        # Shift forward to the next argument and loop again
        shift
    done
fi

verify_host_headers
ensure_vkd3d_proton
prepare_preset
build_lug_wine
post_build_add_overrides
package_artifact
