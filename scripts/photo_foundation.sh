# Sourced by the photo scripts. They compile parts of ZenithCore with swiftc alone, and those import ZenithFoundation.
# build_foundation DIR SWIFTC_FLAGS...: builds that module and its static library in DIR, so a binary moved out of DIR still runs.
build_foundation() {
    local out="$1"
    shift
    swiftc "$@" -module-name ZenithFoundation -emit-module -emit-library -static \
        -emit-module-path "$out/ZenithFoundation.swiftmodule" -o "$out/libZenithFoundation.a" \
        Sources/ZenithFoundation/*/*.swift
}
