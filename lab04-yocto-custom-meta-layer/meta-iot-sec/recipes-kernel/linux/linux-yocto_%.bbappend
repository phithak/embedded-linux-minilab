FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

# Gated on DISTRO_FEATURES to preserve clean layer-check signatures on stock poky
SRC_URI:append = " ${@bb.utils.contains('DISTRO_FEATURES', 'iot-sec-hardening', 'file://iot-hardening.cfg', '', d)}"
