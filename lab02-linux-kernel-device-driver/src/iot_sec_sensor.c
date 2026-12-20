// SPDX-License-Identifier: GPL-2.0
/*
 * iot_sec_sensor.c - Out-of-tree character device driver simulating an
 * IoT security telemetry & tamper sensor (/dev/iot_sec_sensor).
 *
 * Demonstrates:
 *  - Dynamic chrdev allocation (alloc_chrdev_region + cdev + device_create_with_groups)
 *  - read(), write(), unlocked_ioctl() with strict bounds validation
 *  - sysfs attributes under /sys/class/iot_sec/iot_sec_sensor/
 *  - mutex_lock_interruptible() synchronization across all paths
 *  - Clean goto error unwinding on init failure
 */

#include <linux/cdev.h>
#include <linux/device.h>
#include <linux/fs.h>
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/uaccess.h>
#include <linux/version.h>

#include "iot_sec_ioctl.h"

struct iot_sec_dev {
	dev_t devno;
	struct cdev cdev;
	struct class *class;
	struct device *device;
	struct mutex lock; /* Protects all sensor telemetry state below */
	struct iot_sec_status state;
};

static struct iot_sec_dev g_sensor;

static void iot_sec_reset_state_locked(struct iot_sec_dev *sdev)
{
	sdev->state.sample_count = 0;
	sdev->state.last_value = 0;
	sdev->state.threshold = IOT_SEC_DEFAULT_THRESHOLD;
	sdev->state.tamper_alert = 0;
	sdev->state.rate_limit_ms = IOT_SEC_DEFAULT_RATE_LIMIT_MS;
	sdev->state.reserved = 0;
}

/* ---------- sysfs attributes ---------- */

static ssize_t sample_count_show(struct device *dev,
				 struct device_attribute *attr, char *buf)
{
	struct iot_sec_dev *sdev = dev_get_drvdata(dev);
	u32 val;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;
	val = sdev->state.sample_count;
	mutex_unlock(&sdev->lock);

	return sysfs_emit(buf, "%u\n", val);
}
static DEVICE_ATTR_RO(sample_count);

static ssize_t tamper_alert_show(struct device *dev,
				 struct device_attribute *attr, char *buf)
{
	struct iot_sec_dev *sdev = dev_get_drvdata(dev);
	u32 val;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;
	val = sdev->state.tamper_alert;
	mutex_unlock(&sdev->lock);

	return sysfs_emit(buf, "%u\n", val);
}

static ssize_t tamper_alert_store(struct device *dev,
				  struct device_attribute *attr,
				  const char *buf, size_t count)
{
	struct iot_sec_dev *sdev = dev_get_drvdata(dev);
	u32 val;
	int ret;

	ret = kstrtou32(buf, 0, &val);
	if (ret)
		return ret;
	if (val > 1)
		return -EINVAL;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;
	sdev->state.tamper_alert = val;
	mutex_unlock(&sdev->lock);

	return count;
}
static DEVICE_ATTR_RW(tamper_alert);

static ssize_t rate_limit_show(struct device *dev,
			       struct device_attribute *attr, char *buf)
{
	struct iot_sec_dev *sdev = dev_get_drvdata(dev);
	u32 val;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;
	val = sdev->state.rate_limit_ms;
	mutex_unlock(&sdev->lock);

	return sysfs_emit(buf, "%u\n", val);
}

static ssize_t rate_limit_store(struct device *dev,
				struct device_attribute *attr,
				const char *buf, size_t count)
{
	struct iot_sec_dev *sdev = dev_get_drvdata(dev);
	u32 val;
	int ret;

	ret = kstrtou32(buf, 0, &val);
	if (ret)
		return ret;
	if (val > IOT_SEC_MAX_RATE_LIMIT_MS)
		return -EINVAL;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;
	sdev->state.rate_limit_ms = val;
	mutex_unlock(&sdev->lock);

	return count;
}
static DEVICE_ATTR_RW(rate_limit);

static ssize_t threshold_show(struct device *dev,
			      struct device_attribute *attr, char *buf)
{
	struct iot_sec_dev *sdev = dev_get_drvdata(dev);
	u32 val;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;
	val = sdev->state.threshold;
	mutex_unlock(&sdev->lock);

	return sysfs_emit(buf, "%u\n", val);
}

static ssize_t threshold_store(struct device *dev,
			       struct device_attribute *attr,
			       const char *buf, size_t count)
{
	struct iot_sec_dev *sdev = dev_get_drvdata(dev);
	u32 val;
	int ret;

	ret = kstrtou32(buf, 0, &val);
	if (ret)
		return ret;
	if (val < IOT_SEC_MIN_THRESHOLD || val > IOT_SEC_MAX_THRESHOLD)
		return -EINVAL;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;
	sdev->state.threshold = val;
	mutex_unlock(&sdev->lock);

	return count;
}
static DEVICE_ATTR_RW(threshold);

static struct attribute *iot_sec_attrs[] = {
	&dev_attr_sample_count.attr,
	&dev_attr_tamper_alert.attr,
	&dev_attr_rate_limit.attr,
	&dev_attr_threshold.attr,
	NULL,
};
ATTRIBUTE_GROUPS(iot_sec);

/* ---------- file operations ---------- */

static int iot_sec_open(struct inode *inode, struct file *filp)
{
	filp->private_data = container_of(inode->i_cdev, struct iot_sec_dev, cdev);
	return 0;
}

static int iot_sec_release(struct inode *inode, struct file *filp)
{
	return 0;
}

static ssize_t iot_sec_read(struct file *filp, char __user *buf,
			    size_t count, loff_t *ppos)
{
	struct iot_sec_dev *sdev = filp->private_data;
	char kbuf[160];
	int len;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;

	len = scnprintf(kbuf, sizeof(kbuf),
			"sample_count=%u last_value=%u threshold=%u tamper_alert=%u rate_limit_ms=%u\n",
			sdev->state.sample_count,
			sdev->state.last_value,
			sdev->state.threshold,
			sdev->state.tamper_alert,
			sdev->state.rate_limit_ms);

	mutex_unlock(&sdev->lock);

	return simple_read_from_buffer(buf, count, ppos, kbuf, len);
}

static ssize_t iot_sec_write(struct file *filp, const char __user *buf,
			     size_t count, loff_t *ppos)
{
	struct iot_sec_dev *sdev = filp->private_data;
	char kbuf[32];
	size_t n;
	u32 val;
	int ret;

	if (count == 0)
		return -EINVAL;

	n = min(count, sizeof(kbuf) - 1);
	if (copy_from_user(kbuf, buf, n))
		return -EFAULT;
	kbuf[n] = '\0';

	ret = kstrtou32(strim(kbuf), 0, &val);
	if (ret)
		return ret;
	if (val > IOT_SEC_MAX_SAMPLE_VALUE)
		return -EINVAL;

	if (mutex_lock_interruptible(&sdev->lock))
		return -ERESTARTSYS;

	sdev->state.sample_count++;
	sdev->state.last_value = val;
	if (val > sdev->state.threshold) {
		sdev->state.tamper_alert = 1;
		pr_warn_ratelimited("%s: tamper alert triggered (value=%u > threshold=%u)\n",
				    IOT_SEC_DEV_NAME, val, sdev->state.threshold);
	}

	mutex_unlock(&sdev->lock);

	return count;
}

static long iot_sec_ioctl(struct file *filp, unsigned int cmd, unsigned long arg)
{
	struct iot_sec_dev *sdev = filp->private_data;
	struct iot_sec_status st;
	void __user *uarg = (void __user *)arg;
	u32 val;

	if (_IOC_TYPE(cmd) != IOT_SEC_IOC_MAGIC)
		return -ENOTTY;

	switch (cmd) {
	case IOT_SEC_IOC_GET_STATUS:
		if (mutex_lock_interruptible(&sdev->lock))
			return -ERESTARTSYS;
		st = sdev->state;
		mutex_unlock(&sdev->lock);
		if (copy_to_user(uarg, &st, sizeof(st)))
			return -EFAULT;
		return 0;

	case IOT_SEC_IOC_SET_THRESHOLD:
		if (copy_from_user(&val, uarg, sizeof(val)))
			return -EFAULT;
		if (val < IOT_SEC_MIN_THRESHOLD || val > IOT_SEC_MAX_THRESHOLD)
			return -EINVAL;
		if (mutex_lock_interruptible(&sdev->lock))
			return -ERESTARTSYS;
		sdev->state.threshold = val;
		mutex_unlock(&sdev->lock);
		return 0;

	case IOT_SEC_IOC_SET_TAMPER:
		if (copy_from_user(&val, uarg, sizeof(val)))
			return -EFAULT;
		if (val > 1)
			return -EINVAL;
		if (mutex_lock_interruptible(&sdev->lock))
			return -ERESTARTSYS;
		sdev->state.tamper_alert = val;
		mutex_unlock(&sdev->lock);
		return 0;

	case IOT_SEC_IOC_RESET:
		if (mutex_lock_interruptible(&sdev->lock))
			return -ERESTARTSYS;
		iot_sec_reset_state_locked(sdev);
		mutex_unlock(&sdev->lock);
		return 0;

	case IOT_SEC_IOC_SET_RATE_LIMIT:
		if (copy_from_user(&val, uarg, sizeof(val)))
			return -EFAULT;
		if (val > IOT_SEC_MAX_RATE_LIMIT_MS)
			return -EINVAL;
		if (mutex_lock_interruptible(&sdev->lock))
			return -ERESTARTSYS;
		sdev->state.rate_limit_ms = val;
		mutex_unlock(&sdev->lock);
		return 0;

	default:
		return -ENOTTY;
	}
}

static const struct file_operations iot_sec_fops = {
	.owner = THIS_MODULE,
	.open = iot_sec_open,
	.release = iot_sec_release,
	.read = iot_sec_read,
	.write = iot_sec_write,
	.unlocked_ioctl = iot_sec_ioctl,
};

/* ---------- module lifecycle ---------- */

static int __init iot_sec_init(void)
{
	int ret;

	mutex_init(&g_sensor.lock);
	iot_sec_reset_state_locked(&g_sensor);

	ret = alloc_chrdev_region(&g_sensor.devno, 0, 1, IOT_SEC_DEV_NAME);
	if (ret < 0) {
		pr_err("%s: alloc_chrdev_region failed (%d)\n", IOT_SEC_DEV_NAME, ret);
		goto err_mutex;
	}

	cdev_init(&g_sensor.cdev, &iot_sec_fops);
	g_sensor.cdev.owner = THIS_MODULE;
	ret = cdev_add(&g_sensor.cdev, g_sensor.devno, 1);
	if (ret < 0) {
		pr_err("%s: cdev_add failed (%d)\n", IOT_SEC_DEV_NAME, ret);
		goto err_chrdev;
	}

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 4, 0)
	g_sensor.class = class_create(IOT_SEC_CLASS_NAME);
#else
	g_sensor.class = class_create(THIS_MODULE, IOT_SEC_CLASS_NAME);
#endif
	if (IS_ERR(g_sensor.class)) {
		ret = PTR_ERR(g_sensor.class);
		pr_err("%s: class_create failed (%d)\n", IOT_SEC_DEV_NAME, ret);
		goto err_cdev;
	}

	/* Create device node and attach sysfs attribute groups atomically */
	g_sensor.device = device_create_with_groups(g_sensor.class, NULL,
						    g_sensor.devno, &g_sensor,
						    iot_sec_groups,
						    IOT_SEC_DEV_NAME);
	if (IS_ERR(g_sensor.device)) {
		ret = PTR_ERR(g_sensor.device);
		pr_err("%s: device_create_with_groups failed (%d)\n",
		       IOT_SEC_DEV_NAME, ret);
		goto err_class;
	}

	pr_info("%s: loaded (major=%d minor=%d)\n",
		IOT_SEC_DEV_NAME, MAJOR(g_sensor.devno), MINOR(g_sensor.devno));
	return 0;

err_class:
	class_destroy(g_sensor.class);
err_cdev:
	cdev_del(&g_sensor.cdev);
err_chrdev:
	unregister_chrdev_region(g_sensor.devno, 1);
err_mutex:
	mutex_destroy(&g_sensor.lock);
	return ret;
}

static void __exit iot_sec_exit(void)
{
	device_destroy(g_sensor.class, g_sensor.devno);
	class_destroy(g_sensor.class);
	cdev_del(&g_sensor.cdev);
	unregister_chrdev_region(g_sensor.devno, 1);
	mutex_destroy(&g_sensor.lock);
	pr_info("%s: unloaded\n", IOT_SEC_DEV_NAME);
}

module_init(iot_sec_init);
module_exit(iot_sec_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Phithak Thaenkaew");
MODULE_DESCRIPTION("IoT Security Telemetry Character Device Driver (/dev/iot_sec_sensor)");
