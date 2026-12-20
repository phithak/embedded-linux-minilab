SUMMARY = "Hardened Minimal IoT Security Image (meta-iot-sec)"
DESCRIPTION = "Extends core-image-minimal with hardened systemd telemetry daemon \
(iot-telemetry) and systemd-analyze security auditing tools."

require recipes-core/images/core-image-minimal.bb

IMAGE_INSTALL:append = " \
    iot-telemetry \
    systemd-analyze \
"

# Production default: strip debug-tweaks
IMAGE_FEATURES:remove = "debug-tweaks"
