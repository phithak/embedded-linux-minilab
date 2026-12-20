/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Shared ioctl interface for /dev/iot_sec_sensor (kernel & userspace)
 */
#ifndef IOT_SEC_IOCTL_H
#define IOT_SEC_IOCTL_H

#ifdef __KERNEL__
#include <linux/ioctl.h>
#include <linux/types.h>
#else
#include <stdint.h>
#include <sys/ioctl.h>
typedef uint32_t __u32;
#endif

#define IOT_SEC_DEV_NAME		"iot_sec_sensor"
#define IOT_SEC_CLASS_NAME		"iot_sec"
#define IOT_SEC_DEV_PATH		"/dev/" IOT_SEC_DEV_NAME
#define IOT_SEC_SYSFS_DIR		"/sys/class/" IOT_SEC_CLASS_NAME "/" IOT_SEC_DEV_NAME

#define IOT_SEC_DEFAULT_THRESHOLD	500
#define IOT_SEC_DEFAULT_RATE_LIMIT_MS	100
#define IOT_SEC_MIN_THRESHOLD		1
#define IOT_SEC_MAX_THRESHOLD		10000
#define IOT_SEC_MAX_RATE_LIMIT_MS	60000
#define IOT_SEC_MAX_SAMPLE_VALUE	100000

struct iot_sec_status {
	__u32 sample_count;
	__u32 last_value;
	__u32 threshold;
	__u32 tamper_alert;
	__u32 rate_limit_ms;
	__u32 reserved;
};

#define IOT_SEC_IOC_MAGIC		'I'
#define IOT_SEC_IOC_GET_STATUS		_IOR(IOT_SEC_IOC_MAGIC, 1, struct iot_sec_status)
#define IOT_SEC_IOC_SET_THRESHOLD	_IOW(IOT_SEC_IOC_MAGIC, 2, __u32)
#define IOT_SEC_IOC_SET_TAMPER		_IOW(IOT_SEC_IOC_MAGIC, 3, __u32)
#define IOT_SEC_IOC_RESET		_IO(IOT_SEC_IOC_MAGIC, 4)
#define IOT_SEC_IOC_SET_RATE_LIMIT	_IOW(IOT_SEC_IOC_MAGIC, 5, __u32)

#endif /* IOT_SEC_IOCTL_H */
