# meta-iot-sec

Custom Yocto Project (**Scarthgap 5.0 LTS**) meta-layer for hardened IoT Linux
images targeting `qemuarm64`.

## Layer Dependencies
* `core` (`poky/meta`)
* `openembedded-layer` (`meta-openembedded/meta-oe`)
* `meta-python` (`meta-openembedded/meta-python`, required by `meta-networking`)
* `networking-layer` (`meta-openembedded/meta-networking`, provides `mbedtls`)

## Opt-in Hardening Feature
Add `iot-sec-hardening` to `DISTRO_FEATURES` in `local.conf` to enable the
`linux-yocto` kernel hardening configuration fragment (`iot-hardening.cfg`).
Keeping this gated ensures `yocto-check-layer` passes with zero side effects
on unrelated images.

## Maintainer
Phithak Thaenkaew <dev@phithak.com>

## Patches
No out-of-tree patches are currently carried in this layer.
