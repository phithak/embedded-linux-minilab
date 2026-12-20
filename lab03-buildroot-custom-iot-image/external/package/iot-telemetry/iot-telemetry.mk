################################################################################
#
# iot-telemetry
#
################################################################################

IOT_TELEMETRY_VERSION = 1.0.0
IOT_TELEMETRY_SITE = $(BR2_EXTERNAL_IOT_SEC_BR2_PATH)/package/iot-telemetry/src
IOT_TELEMETRY_SITE_METHOD = local
IOT_TELEMETRY_LICENSE = Apache-2.0
IOT_TELEMETRY_DEPENDENCIES = mbedtls

define IOT_TELEMETRY_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) $(TARGET_CONFIGURE_OPTS) -C $(@D)
endef

define IOT_TELEMETRY_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/iot-telemetryd $(TARGET_DIR)/usr/bin/iot-telemetryd
endef

$(eval $(generic-package))
