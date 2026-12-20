// SPDX-License-Identifier: GPL-2.0
/*
 * test_sensor.c - Userspace verification & concurrency stress test for
 * /dev/iot_sec_sensor (Lab 02).
 */

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include "iot_sec_ioctl.h"

#define NUM_WRITERS		8
#define WRITES_PER_THREAD	250
#define EXPECTED_SAMPLES	(NUM_WRITERS * WRITES_PER_THREAD)
#define NUM_READERS		2

static volatile int g_stop_readers;
static int g_failures;

static void check(int cond, const char *label)
{
	if (cond) {
		printf("[PASS] %s\n", label);
	} else {
		fprintf(stderr, "[FAIL] %s (errno=%d: %s)\n",
			label, errno, strerror(errno));
		g_failures++;
	}
}

static int read_sysfs_u32(const char *attr, uint32_t *out)
{
	char path[128], buf[64];
	int fd;
	ssize_t n;

	snprintf(path, sizeof(path), "%s/%s", IOT_SEC_SYSFS_DIR, attr);
	fd = open(path, O_RDONLY);
	if (fd < 0)
		return -1;
	n = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (n <= 0)
		return -1;
	buf[n] = '\0';
	*out = (uint32_t)strtoul(buf, NULL, 10);
	return 0;
}

static int write_sysfs_str(const char *attr, const char *val)
{
	char path[128];
	int fd;
	ssize_t n;

	snprintf(path, sizeof(path), "%s/%s", IOT_SEC_SYSFS_DIR, attr);
	fd = open(path, O_WRONLY);
	if (fd < 0)
		return -1;
	n = write(fd, val, strlen(val));
	close(fd);
	return (n == (ssize_t)strlen(val)) ? 0 : -1;
}

static void *writer_thread(void *arg)
{
	long id = (long)arg;
	int fd = open(IOT_SEC_DEV_PATH, O_RDWR);
	char msg[32];
	int i;

	if (fd < 0)
		return (void *)-1;

	for (i = 0; i < WRITES_PER_THREAD; i++) {
		int len = snprintf(msg, sizeof(msg), "%ld\n", (id * 10) + (i % 400));

		if (write(fd, msg, len) != len) {
			close(fd);
			return (void *)-1;
		}
	}
	close(fd);
	return NULL;
}

static void *reader_thread(void *arg)
{
	int fd = open(IOT_SEC_DEV_PATH, O_RDONLY);
	struct iot_sec_status st;
	char buf[160];
	(void)arg;

	if (fd < 0)
		return (void *)-1;

	while (!g_stop_readers) {
		lseek(fd, 0, SEEK_SET);
		if (read(fd, buf, sizeof(buf) - 1) < 0) {
			close(fd);
			return (void *)-1;
		}
		if (ioctl(fd, IOT_SEC_IOC_GET_STATUS, &st) != 0) {
			close(fd);
			return (void *)-1;
		}
	}
	close(fd);
	return NULL;
}

int main(void)
{
	int fd;
	struct iot_sec_status st;
	char rbuf[160];
	ssize_t n;
	uint32_t v;
	pthread_t writers[NUM_WRITERS];
	pthread_t readers[NUM_READERS];
	void *ret;
	long i;
	int rc;

	printf("=== Lab 02 Userspace Verification Suite (%s) ===\n", IOT_SEC_DEV_PATH);

	fd = open(IOT_SEC_DEV_PATH, O_RDWR);
	check(fd >= 0, "open(" IOT_SEC_DEV_PATH ")");
	if (fd < 0)
		return 1;

	/* Test 1: Reset + write() + read() + IOT_SEC_IOC_GET_STATUS */
	rc = ioctl(fd, IOT_SEC_IOC_RESET);
	check(rc == 0, "ioctl(IOT_SEC_IOC_RESET)");

	n = write(fd, "123\n", 4);
	check(n == 4, "write('123\\n') returns 4");

	lseek(fd, 0, SEEK_SET);
	n = read(fd, rbuf, sizeof(rbuf) - 1);
	if (n >= 0)
		rbuf[n] = '\0';
	check(n > 0 && strstr(rbuf, "sample_count=1 last_value=123") != NULL,
	      "read() returns expected telemetry string");
	printf("       telemetry: %s", (n > 0) ? rbuf : "<err>\n");

	rc = ioctl(fd, IOT_SEC_IOC_GET_STATUS, &st);
	check(rc == 0 && st.sample_count == 1 && st.last_value == 123 &&
	      st.tamper_alert == 0 && st.threshold == IOT_SEC_DEFAULT_THRESHOLD,
	      "ioctl(IOT_SEC_IOC_GET_STATUS) matches state");

	/* Test 2: Threshold & automatic tamper alert trigger */
	v = 200;
	check(ioctl(fd, IOT_SEC_IOC_SET_THRESHOLD, &v) == 0,
	      "ioctl(IOT_SEC_IOC_SET_THRESHOLD, 200)");
	check(write(fd, "350\n", 4) == 4, "write('350\\n') exceeds threshold");
	check(ioctl(fd, IOT_SEC_IOC_GET_STATUS, &st) == 0 && st.tamper_alert == 1,
	      "tamper_alert latched to 1 on threshold breach");
	check(read_sysfs_u32("sample_count", &v) == 0 && v == 2,
	      "sysfs sample_count == 2");
	check(read_sysfs_u32("tamper_alert", &v) == 0 && v == 1,
	      "sysfs tamper_alert == 1");

	/* Test 3: sysfs RW (rate_limit, tamper_alert clear) */
	check(write_sysfs_str("rate_limit", "250\n") == 0, "sysfs write rate_limit=250");
	check(read_sysfs_u32("rate_limit", &v) == 0 && v == 250, "sysfs read rate_limit==250");
	check(write_sysfs_str("tamper_alert", "0\n") == 0, "sysfs write tamper_alert=0");
	check(read_sysfs_u32("tamper_alert", &v) == 0 && v == 0, "sysfs read tamper_alert==0");

	/* Test 4: Negative bounds & invalid ioctl handling */
	rc = ioctl(fd, _IO(IOT_SEC_IOC_MAGIC, 99));
	check(rc == -1 && errno == ENOTTY, "unknown ioctl returns ENOTTY");
	v = 999999;
	rc = ioctl(fd, IOT_SEC_IOC_SET_THRESHOLD, &v);
	check(rc == -1 && errno == EINVAL, "out-of-range threshold returns EINVAL");
	v = 5;
	rc = ioctl(fd, IOT_SEC_IOC_SET_TAMPER, &v);
	check(rc == -1 && errno == EINVAL, "invalid tamper flag returns EINVAL");
	n = write(fd, "not-a-number\n", 13);
	check(n == -1 && errno == EINVAL, "non-numeric write() returns EINVAL");

	/* Test 5: Multi-threaded concurrency stress test */
	check(ioctl(fd, IOT_SEC_IOC_RESET) == 0, "reset before concurrency stress test");
	v = 10000;
	check(ioctl(fd, IOT_SEC_IOC_SET_THRESHOLD, &v) == 0, "raise threshold to 10000");

	g_stop_readers = 0;
	for (i = 0; i < NUM_READERS; i++)
		pthread_create(&readers[i], NULL, reader_thread, (void *)i);
	for (i = 0; i < NUM_WRITERS; i++)
		pthread_create(&writers[i], NULL, writer_thread, (void *)i);

	int thread_err = 0;
	for (i = 0; i < NUM_WRITERS; i++) {
		pthread_join(writers[i], &ret);
		if (ret != NULL)
			thread_err++;
	}
	g_stop_readers = 1;
	for (i = 0; i < NUM_READERS; i++) {
		pthread_join(readers[i], &ret);
		if (ret != NULL)
			thread_err++;
	}
	check(thread_err == 0, "all concurrent reader/writer threads succeeded");

	rc = ioctl(fd, IOT_SEC_IOC_GET_STATUS, &st);
	printf("       post-stress sample_count=%u (expected=%u)\n",
	       st.sample_count, EXPECTED_SAMPLES);
	check(rc == 0 && st.sample_count == EXPECTED_SAMPLES,
	      "mutex preserved exact sample_count under concurrency");

	close(fd);
	printf("=== Result: %s (%d failures) ===\n",
	       g_failures == 0 ? "ALL TESTS PASSED" : "FAILED", g_failures);
	return g_failures == 0 ? 0 : 1;
}
