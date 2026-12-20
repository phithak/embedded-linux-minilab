# Lab 02: Out-of-tree Linux Kernel Module & Userspace Test Suite
#
# Usage:
#   make                                # Native build (module + test_sensor)
#   make arm64-module KDIR=/path/to/k   # Cross-compile ARM64 .ko
#   make user-arm64                     # Static ARM64 userspace test binary
#   make clean

obj-m := iot_sec_sensor.o

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

CC_NATIVE ?= gcc
CC_ARM64  ?= aarch64-linux-gnu-gcc
CFLAGS_USER := -O2 -Wall -Wextra -Werror -pthread

.PHONY: all module user arm64-module user-arm64 clean

all: module user

module:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

user: test_sensor

test_sensor: test_sensor.c iot_sec_ioctl.h
	$(CC_NATIVE) $(CFLAGS_USER) -o $@ test_sensor.c

arm64-module:
	$(MAKE) -C $(KDIR) M=$(PWD) ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules

user-arm64: test_sensor_arm64

test_sensor_arm64: test_sensor.c iot_sec_ioctl.h
	$(CC_ARM64) $(CFLAGS_USER) -static -o $@ test_sensor.c

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean || true
	rm -f test_sensor test_sensor_arm64
