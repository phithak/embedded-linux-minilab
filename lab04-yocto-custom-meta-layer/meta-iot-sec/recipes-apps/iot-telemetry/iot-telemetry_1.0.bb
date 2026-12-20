SUMMARY = "IoT Security Authenticated Telemetry Daemon (Mbed TLS AES-256-GCM)"
DESCRIPTION = "Custom C telemetry daemon using Mbed TLS AES-256-GCM authenticated encryption, \
running under an unprivileged system user with hardened systemd sandboxing."
LICENSE = "Apache-2.0"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/Apache-2.0;md5=89aea4e17d99a7cacdbeed46a0096b10"

DEPENDS = "mbedtls"

SRC_URI = " \
    file://iot_telemetryd.c \
    file://iot-telemetry.service \
"

S = "${WORKDIR}"

inherit systemd useradd

USERADD_PACKAGES = "${PN}"
USERADD_PARAM:${PN} = "--system --no-create-home --home-dir /nonexistent --shell /sbin/nologin --user-group iotsec"

SYSTEMD_SERVICE:${PN} = "iot-telemetry.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

do_compile() {
    ${CC} ${CFLAGS} ${LDFLAGS} -Wall -Wextra -Werror \
        ${S}/iot_telemetryd.c -o ${B}/iot-telemetryd -lmbedcrypto
}

do_install() {
    install -d ${D}${bindir}
    install -m 0755 ${B}/iot-telemetryd ${D}${bindir}/iot-telemetryd

    install -d ${D}${systemd_system_unitdir}
    install -m 0644 ${S}/iot-telemetry.service ${D}${systemd_system_unitdir}/iot-telemetry.service
}
