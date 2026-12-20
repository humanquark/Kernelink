// SPDX-License-Identifier: GPL-2.0
/*
 * kernelink.c -- Kernel-space CPU thermal controller
 *
 * Alpha control model:
 *   - sample physical CPU thermal zones in a delayed work item
 *   - apply a per-cluster FREQ_QOS_MAX request
 *   - no thermal trip, governor, hotplug or PMIC register mutation
 *   - all requests are removed in module exit
 *
 * The controller is deliberately layered:
 *   1. zone discovery / validation
 *   2. per-cluster object + freq_qos request
 *   3. temperature policy mapping
 *   4. smoothed output limiter
 *   5. optional sysfs snapshot for user-space observation
 */

#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/thermal.h>
#include <linux/cpufreq.h>
#include <linux/pm_qos.h>
#include <linux/slab.h>
#include <linux/workqueue.h>
#include <linux/jiffies.h>
#include <linux/err.h>
#include <linux/string.h>
#include <linux/delay.h>
#include <linux/cpumask.h>
#include <linux/sysfs.h>
#include <linux/kobject.h>
#include <linux/mutex.h>
#include <linux/device.h>
#include <linux/atomic.h>
#include <linux/version.h>
#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 11, 0)
#include <linux/kstrtox.h>
#endif
#include "kernelink_math.h"

/* Compatibility matrix:
 *   5.x      : public struct, no public trip getter API
 *   6.6..6.9 : public struct, thermal_zone_get_num_trips/get_trip
 *   6.10+    : opaque struct, thermal_zone_for_each_trip
 *
 * Explicit overrides support vendor kernels that backported one API set
 * without changing LINUX_VERSION_CODE. */
#ifndef KERNELINK_USE_LEGACY_TRIP_API
#define KERNELINK_USE_LEGACY_TRIP_API (LINUX_VERSION_CODE < KERNEL_VERSION(6, 10, 0))
#endif

#ifndef KERNELINK_TRIP_API
#if KERNELINK_USE_LEGACY_TRIP_API
#define KERNELINK_TRIP_API 1
#else
#define KERNELINK_TRIP_API 2
#endif
#endif
/* 5.x has neither public trip getter API. Force this explicitly when
 * compiling against a 5.x kernel tree if a vendor backport is absent. */
#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 6, 0) && !defined(KERNELINK_FORCE_TRIP_API)
#undef KERNELINK_TRIP_API
#define KERNELINK_TRIP_API 0
#endif

#ifndef KERNELINK_USE_LEGACY_ZONE_STRUCT
#define KERNELINK_USE_LEGACY_ZONE_STRUCT (LINUX_VERSION_CODE < KERNEL_VERSION(6, 10, 0))
#endif

#define KI_MAX_CLUSTERS 16
#define KI_MAX_ZONES 64
#define KI_DEFAULT_WALL_C 95
#define KI_MIN_WALL_C 70
#define KI_MAX_WALL_C 105
#define KI_DEFAULT_TARGET_MARGIN_C 5
#define KI_DEFAULT_KNEE_MARGIN_C 8
#define KI_DEFAULT_INTERVAL_MS 100
#define KI_MIN_INTERVAL_MS 50
#define KI_MAX_INTERVAL_MS 2000
#define KI_DEFAULT_STEP_PCT 15
#define KI_DEFAULT_MIN_SCALE 25
#define KI_DEFAULT_START_DELAY_MS 30000
#define KI_MAX_MIN_SCALE 70

static int wall_c = KI_DEFAULT_WALL_C;
module_param(wall_c, int, 0444);
MODULE_PARM_DESC(wall_c, "Hard wall temperature in C (70..105, default 95)");

static int target_margin_c = KI_DEFAULT_TARGET_MARGIN_C;
module_param(target_margin_c, int, 0444);
MODULE_PARM_DESC(target_margin_c, "Target = wall - margin in C (default 5)");

static int knee_margin_c = KI_DEFAULT_KNEE_MARGIN_C;
module_param(knee_margin_c, int, 0444);
MODULE_PARM_DESC(knee_margin_c, "Full frequency threshold = target - margin in C (default 8)");

static int interval_ms = KI_DEFAULT_INTERVAL_MS;
module_param(interval_ms, int, 0444);
MODULE_PARM_DESC(interval_ms, "Sampling interval in ms (default 100, min 50)");

static int max_step_pct = KI_DEFAULT_STEP_PCT;
module_param(max_step_pct, int, 0444);
MODULE_PARM_DESC(max_step_pct, "Max output change per sample in percent (default 15)");

static int min_scale = KI_DEFAULT_MIN_SCALE;
module_param(min_scale, int, 0444);
MODULE_PARM_DESC(min_scale, "Minimum scale percent (1..70, default 25)");

static int enabled = 1;
module_param(enabled, int, 0444);
MODULE_PARM_DESC(enabled, "Enable control (default 1)");

static int debug;
module_param(debug, int, 0444);
MODULE_PARM_DESC(debug, "Verbose control logging (default 0)");

static int startup_delay_ms = KI_DEFAULT_START_DELAY_MS;
module_param(startup_delay_ms, int, 0444);
MODULE_PARM_DESC(startup_delay_ms, "Delay before first control sample in ms (default 30000)");

static char zone_list[2048] = "";
module_param_string(zones, zone_list, sizeof(zone_list), 0444);
MODULE_PARM_DESC(zones, "Optional comma-separated CPU thermal zone type names");

struct ki_zone {
	struct thermal_zone_device *tz;
	char name[THERMAL_NAME_LENGTH];
	int passive_trip_mc;
};

struct ki_cluster {
	struct cpufreq_policy *policy;
	struct freq_qos_request qos_req;
	unsigned int hw_min_freq;
	unsigned int hw_max_freq;
	unsigned int cap_freq;
	int active;
	int cap_active;
	unsigned int cpu;
};

static struct ki_zone ki_zones[KI_MAX_ZONES];
static int ki_zone_count;

static struct ki_cluster ki_clusters[KI_MAX_CLUSTERS];
static int ki_cluster_count;

static struct delayed_work ki_work;
static atomic_t ki_ready = ATOMIC_INIT(0);
static int ki_last_temp_mc;
static int ki_last_scale = 100;
static DEFINE_MUTEX(ki_lock);
static struct kobject *ki_kobj;

static int ki_str_contains(const char *s, const char *needle)
{
	if (!s || !needle)
		return 0;
	return strstr(s, needle) != NULL;
}

static int ki_is_cpu_zone_name(const char *type)
{
	if (!type)
		return 0;
	if (!strncmp(type, "cpu-", 4))
		return 1;
	if (!strncmp(type, "cpu", 3))
		return 1;
	return 0;
}

static struct device *ki_zone_device(struct thermal_zone_device *tz)
{
#if KERNELINK_USE_LEGACY_ZONE_STRUCT
	return &tz->device;
#else
	return thermal_zone_device(tz);
#endif
}

/*
 * A registered thermal zone can be unregistered by its driver after init.
 * thermal_zone_get_zone_by_name() does not take a device reference, so the
 * module must pin every zone it keeps and drop the reference on exit.
 * Returns 1 when a new zone was added, 0 otherwise.
 */
static int ki_zone_add(struct thermal_zone_device *tz, const char *name, int trusted)
{
	int i;
	struct device *dev;

	if (!tz || !name)
		return 0;
	if (!trusted) {
		if (!ki_is_cpu_zone_name(name))
			return 0;
		if (ki_str_contains(name, "cpu_therm") || ki_str_contains(name, "cpu-therm"))
			return 0;
	}
	if (ki_zone_count >= (int)ARRAY_SIZE(ki_zones))
		return 0;
	for (i = 0; i < ki_zone_count; i++) {
		if (ki_zones[i].tz == tz)
			return 0;
	}

	dev = ki_zone_device(tz);
	if (!dev)
		return 0;
	get_device(dev);
	if (!device_is_registered(dev)) {
		put_device(dev);
		return 0;
	}
	ki_zones[ki_zone_count].tz = tz;
	strscpy(ki_zones[ki_zone_count].name, name,
		sizeof(ki_zones[ki_zone_count].name));
	ki_zones[ki_zone_count].passive_trip_mc = 0;
	ki_zone_count++;
	return 1;
}

/*
 * Trip metadata is diagnostic only. 5.x has no public getter; 6.6 uses
 * per-index getters; 6.10+ provides a locked iterator.
 */
#if KERNELINK_TRIP_API == 1
static void ki_read_zone_trip(struct ki_zone *z)
{
	struct thermal_trip trip;
	int best = 0;
	int i, num;

	num = thermal_zone_get_num_trips(z->tz);
	for (i = 0; i < num; i++) {
		if (thermal_zone_get_trip(z->tz, i, &trip))
			continue;
		if (trip.type != THERMAL_TRIP_PASSIVE)
			continue;
		if (trip.temperature < 50000 || trip.temperature > 130000)
			continue;
		if (best == 0 || trip.temperature < best)
			best = trip.temperature;
	}
	z->passive_trip_mc = best;
}
#elif KERNELINK_TRIP_API == 2
static int ki_trip_cb(struct thermal_trip *trip, void *data)
{
	int *best = data;

	if (!trip || trip->type != THERMAL_TRIP_PASSIVE)
		return 0;
	if (trip->temperature < 50000 || trip->temperature > 130000)
		return 0;
	if (*best == 0 || trip->temperature < *best)
		*best = trip->temperature;
	return 0;
}

static void ki_read_zone_trip(struct ki_zone *z)
{
	int best = 0;

	thermal_zone_for_each_trip(z->tz, ki_trip_cb, &best);
	z->passive_trip_mc = best;
}
#else
static void ki_read_zone_trip(struct ki_zone *z)
{
	z->passive_trip_mc = 0;
}
#endif

static void ki_try_add_zone(const char *name, int trusted)
{
	struct thermal_zone_device *tz;

	tz = thermal_zone_get_zone_by_name(name);
	if (IS_ERR_OR_NULL(tz))
		return;
	if (ki_zone_add(tz, name, trusted)) {
		struct ki_zone *z = &ki_zones[ki_zone_count - 1];

		ki_read_zone_trip(z);
	}
}

static void ki_scan_explicit_zones(void)
{
	char *tmp, *p, *tok;

	if (!zone_list[0])
		return;
	tmp = kstrdup(zone_list, GFP_KERNEL);
	if (!tmp)
		return;
	p = tmp;
	while ((tok = strsep(&p, ",")) != NULL) {
		while (*tok == ' ' || *tok == '\t')
			tok++;
		if (*tok)
			ki_try_add_zone(tok, 1);
	}
	kfree(tmp);
}

static void ki_scan_known_zones(void)
{
	char name[THERMAL_NAME_LENGTH];
	int c, a, b;

	/*
	 * Physical CPU zones are enumerable only by type name on this kernel.
	 * Covers:
	 *   cpu-0-0-0, cpu-0-1-0, ...   (SM8750 and many Snapdragon SoCs)
	 *   cpu-1-2-1, cpu-2-0-0, ...   (cluster / CPU sub-sensor names)
	 *   cpu-0-0, cpu-1-0           (older two-part names)
	 *   cpu-0, cpu-1               (minimal fallbacks)
	 */
	for (c = 0; c < 4; c++) {
		snprintf(name, sizeof(name), "cpu-%d", c);
		ki_try_add_zone(name, 0);
		for (a = 0; a < 16; a++) {
			snprintf(name, sizeof(name), "cpu-%d-%d", c, a);
			ki_try_add_zone(name, 0);
			for (b = 0; b < 16; b++) {
				snprintf(name, sizeof(name), "cpu-%d-%d-%d", c, a, b);
				ki_try_add_zone(name, 0);
			}
		}
	}
}

static int ki_read_temp_mc(int *out_mc)
{
	int i, temp, max_temp = THERMAL_TEMP_INVALID;

	for (i = 0; i < ki_zone_count; i++) {
		if (!ki_zones[i].tz)
			continue;
		if (thermal_zone_get_temp(ki_zones[i].tz, &temp) != 0)
			continue;
		if (temp < -40000 || temp > 150000)
			continue;
		if (temp > max_temp)
			max_temp = temp;
	}
	if (max_temp == THERMAL_TEMP_INVALID)
		return -EAGAIN;
	*out_mc = max_temp;
	return 0;
}

static int ki_add_policy(struct cpufreq_policy *policy)
{
	struct ki_cluster *c;
	int i, ret;

	if (!policy)
		return -EINVAL;
	mutex_lock(&ki_lock);
	for (i = 0; i < ki_cluster_count; i++) {
		if (ki_clusters[i].policy == policy) {
			mutex_unlock(&ki_lock);
			return 0;
		}
	}
	if (ki_cluster_count >= KI_MAX_CLUSTERS) {
		mutex_unlock(&ki_lock);
		return -ENOSPC;
	}

	c = &ki_clusters[ki_cluster_count];
	memset(c, 0, sizeof(*c));
	c->policy = policy;
	c->cpu = policy->cpu;
	/*
	 * cpuinfo is the stable hardware range. policy->min/max are runtime
	 * aggregates and policy->max already includes our own max request.
	 * Never use those as the control range or the module will ratchet
	 * itself down permanently.
	 */
	c->hw_min_freq = policy->cpuinfo.min_freq;
	c->hw_max_freq = policy->cpuinfo.max_freq;
	c->cap_freq = KI_CAP_RELEASE;

	ret = freq_qos_add_request(&policy->constraints, &c->qos_req,
				   FREQ_QOS_MAX, KI_CAP_RELEASE);
	if (ret < 0) {
		c->policy = NULL;
		mutex_unlock(&ki_lock);
		return ret;
	}
	c->active = 1;
	ki_cluster_count++;
	if (debug)
		pr_info("kernelink: policy cpu=%u hw_min=%u hw_max=%u\n",
			c->cpu, c->hw_min_freq, c->hw_max_freq);
	mutex_unlock(&ki_lock);
	return 1;
}

static void ki_remove_policy(struct cpufreq_policy *policy)
{
	int i, j;

	if (!policy)
		return;
	mutex_lock(&ki_lock);
	i = 0;
	while (i < ki_cluster_count) {
		if (ki_clusters[i].policy != policy) {
			i++;
			continue;
		}
		if (ki_clusters[i].active)
			freq_qos_remove_request(&ki_clusters[i].qos_req);
		cpufreq_cpu_put(ki_clusters[i].policy);
		for (j = i + 1; j < ki_cluster_count; j++)
			ki_clusters[j - 1] = ki_clusters[j];
		ki_cluster_count--;
		memset(&ki_clusters[ki_cluster_count], 0,
		       sizeof(ki_clusters[ki_cluster_count]));
	}
	mutex_unlock(&ki_lock);
}

static void ki_discover_clusters(void)
{
	unsigned int cpu;

	ki_cluster_count = 0;
	for_each_online_cpu(cpu) {
		struct cpufreq_policy *p = cpufreq_cpu_get(cpu);
		int ret;

		if (!p)
			continue;
		ret = ki_add_policy(p);
		if (ret != 1)
			cpufreq_cpu_put(p);
	}
}

static int ki_cpufreq_notify(struct notifier_block *nb, unsigned long val,
			     void *data)
{
	struct cpufreq_policy *policy = data;
	struct cpufreq_policy *p;

	if (!policy)
		return NOTIFY_DONE;
	if (val == CPUFREQ_REMOVE_POLICY) {
		ki_remove_policy(policy);
	} else if (val == CPUFREQ_CREATE_POLICY) {
		p = cpufreq_cpu_get(policy->cpu);
		if (p) {
			int ret = ki_add_policy(p);

			if (ret != 1)
				cpufreq_cpu_put(p);
		}
	}
	return NOTIFY_OK;
}

static struct notifier_block ki_cpufreq_nb = {
	.notifier_call = ki_cpufreq_notify,
};
static int ki_notifier_registered;

static int ki_scale_from_temp(int temp_mc)
{
	int wall = wall_c * 1000;
	int target = (wall_c - target_margin_c) * 1000;
	int knee = (wall_c - target_margin_c - knee_margin_c) * 1000;
	int min_pct = min_scale;
	int mid_pct = 70;

	if (temp_mc <= knee)
		return 100;
	if (temp_mc >= wall)
		return min_pct;
	if (temp_mc <= target) {
		int span = target > knee ? target - knee : 1;
		return 100 - (temp_mc - knee) * (100 - mid_pct) / span;
	}
	{
		int span = wall > target ? wall - target : 1;
		return mid_pct - (temp_mc - target) * (mid_pct - min_pct) / span;
	}
}

static void ki_update_clusters(int temp_mc)
{
	int i, scale;
	unsigned int next, pmin, pmax;
	int cap_active;
	int ret;

	mutex_lock(&ki_lock);
	scale = ki_scale_from_temp(temp_mc);
	for (i = 0; i < ki_cluster_count; i++) {
		struct ki_cluster *c = &ki_clusters[i];

		if (!c->active || !c->policy)
			continue;
		/*
		 * pmin/pmax are runtime aggregates for diagnostics and for the
		 * first step when a restriction is applied. They are never the
		 * frequency-control base: pmax includes our own max request.
		 */
		pmin = READ_ONCE(c->policy->min);
		pmax = READ_ONCE(c->policy->max);
		if (pmin == 0 || pmax == 0 || pmin > pmax)
			continue;

		next = ki_next_cap(c->hw_min_freq, c->hw_max_freq,
				   pmin, pmax, scale, min_scale,
				   max_step_pct, c->cap_active,
				   c->cap_freq, &cap_active);
		if (next == KI_CAP_RELEASE) {
			if (!c->cap_active)
				continue;
			ret = freq_qos_update_request(&c->qos_req,
						      FREQ_QOS_MAX_DEFAULT_VALUE);
			if (ret >= 0) {
				c->cap_active = 0;
				c->cap_freq = KI_CAP_RELEASE;
			} else {
				pr_warn("kernelink: freq_qos release failed %d\n",
					ret);
			}
			continue;
		}
		if (!cap_active)
			continue;
		if (c->cap_active && next == c->cap_freq)
			continue;
		ret = freq_qos_update_request(&c->qos_req, (s32)next);
		if (ret >= 0) {
			c->cap_active = 1;
			c->cap_freq = next;
			if (debug)
				pr_info("kernelink: cpu=%u temp=%d scale=%d freq=%u\n",
					c->cpu, temp_mc, scale, next);
		} else {
			pr_warn("kernelink: freq_qos_update_request failed %d\n", ret);
		}
	}
	ki_last_temp_mc = temp_mc;
	ki_last_scale = scale;
	mutex_unlock(&ki_lock);
}

static void ki_work_fn(struct work_struct *work)
{
	int temp_mc;

	if (!atomic_read(&ki_ready) || !enabled)
		return;
	if (ki_read_temp_mc(&temp_mc) == 0)
		ki_update_clusters(temp_mc);
	if (atomic_read(&ki_ready))
		schedule_delayed_work(&ki_work, msecs_to_jiffies(interval_ms));
}

static void ki_remove_all_zones(void)
{
	int i;

	mutex_lock(&ki_lock);
	for (i = 0; i < ki_zone_count; i++) {
		if (ki_zones[i].tz) {
			put_device(ki_zone_device(ki_zones[i].tz));
			ki_zones[i].tz = NULL;
		}
	}
	ki_zone_count = 0;
	mutex_unlock(&ki_lock);
}

static void ki_remove_all_requests(void)
{
	int i;

	mutex_lock(&ki_lock);
	for (i = 0; i < ki_cluster_count; i++) {
		struct ki_cluster *c = &ki_clusters[i];

		if (!c->active)
			continue;
		freq_qos_remove_request(&c->qos_req);
		if (c->policy) {
			cpufreq_cpu_put(c->policy);
			c->policy = NULL;
		}
		c->active = 0;
	}
	ki_cluster_count = 0;
	mutex_unlock(&ki_lock);
}

static ssize_t zone_list_show(struct kobject *kobj, struct kobj_attribute *attr,
			      char *buf)
{
	int i, n = 0;

	mutex_lock(&ki_lock);
	for (i = 0; i < ki_zone_count && n < PAGE_SIZE - 80; i++) {
		int temp = -1;

		if (thermal_zone_get_temp(ki_zones[i].tz, &temp))
			temp = -1;
		n += scnprintf(buf + n, PAGE_SIZE - n, "%s: temp=%d trip=%d\n",
			       ki_zones[i].name, temp,
			       ki_zones[i].passive_trip_mc);
	}
	mutex_unlock(&ki_lock);
	return n;
}

static ssize_t cluster_list_show(struct kobject *kobj, struct kobj_attribute *attr,
				 char *buf)
{
	int i, n = 0;

	mutex_lock(&ki_lock);
	for (i = 0; i < ki_cluster_count && n < PAGE_SIZE - 80; i++) {
		struct ki_cluster *c = &ki_clusters[i];

		if (!c->policy)
			continue;
		n += scnprintf(buf + n, PAGE_SIZE - n,
			       "cpu=%u hw_min=%u hw_max=%u cap=",
			       c->cpu, c->hw_min_freq, c->hw_max_freq);
		if (c->cap_active)
			n += scnprintf(buf + n, PAGE_SIZE - n, "%u",
				       c->cap_freq);
		else
			n += scnprintf(buf + n, PAGE_SIZE - n, "release");
		n += scnprintf(buf + n, PAGE_SIZE - n,
			       " effective_max=%u scale=%d\n",
			       READ_ONCE(c->policy->max), ki_last_scale);
	}
	mutex_unlock(&ki_lock);
	return n;
}

static ssize_t status_show(struct kobject *kobj, struct kobj_attribute *attr,
			   char *buf)
{
	ssize_t n;

	mutex_lock(&ki_lock);
	n = scnprintf(buf, PAGE_SIZE,
		      "ready=%d enabled=%d temp_mc=%d scale=%d clusters=%d zones=%d wall_c=%d target_mc=%d knee_mc=%d interval_ms=%d\n",
		      atomic_read(&ki_ready), enabled, ki_last_temp_mc, ki_last_scale,
		      ki_cluster_count, ki_zone_count, wall_c,
		      (wall_c - target_margin_c) * 1000,
		      (wall_c - target_margin_c - knee_margin_c) * 1000,
		      interval_ms);
	mutex_unlock(&ki_lock);
	return n;
}

static ssize_t wall_c_show(struct kobject *kobj, struct kobj_attribute *attr,
			   char *buf)
{
	ssize_t n;

	mutex_lock(&ki_lock);
	n = scnprintf(buf, PAGE_SIZE, "%d\n", wall_c);
	mutex_unlock(&ki_lock);
	return n;
}

static ssize_t wall_c_store(struct kobject *kobj, struct kobj_attribute *attr,
			    const char *buf, size_t count)
{
	int val;
	int ret;

	ret = kstrtoint(buf, 10, &val);
	if (ret)
		return ret;
	if (val < KI_MIN_WALL_C || val > KI_MAX_WALL_C)
		return -EINVAL;

	mutex_lock(&ki_lock);
	wall_c = val;
	mutex_unlock(&ki_lock);
	if (debug)
		pr_info("kernelink: wall_c set to %d C\n", val);
	return count;
}

static struct kobj_attribute ki_attr_wall =
	__ATTR(wall_c, 0644, wall_c_show, wall_c_store);
static struct kobj_attribute ki_attr_status =
	__ATTR(status, 0444, status_show, NULL);
static struct kobj_attribute ki_attr_zones =
	__ATTR(zones, 0444, zone_list_show, NULL);
static struct kobj_attribute ki_attr_clusters =
	__ATTR(clusters, 0444, cluster_list_show, NULL);

static struct attribute *ki_attrs[] = {
	&ki_attr_wall.attr,
	&ki_attr_status.attr,
	&ki_attr_zones.attr,
	&ki_attr_clusters.attr,
	NULL,
};

static const struct attribute_group ki_attr_group = {
	.attrs = ki_attrs,
};

static int __init kernelink_init(void)
{
	int ret;

	BUILD_BUG_ON(KI_CAP_RELEASE != (unsigned int)FREQ_QOS_MAX_DEFAULT_VALUE);
	if (wall_c < KI_MIN_WALL_C || wall_c > KI_MAX_WALL_C) {
		pr_err("kernelink: invalid wall_c=%d\n", wall_c);
		return -EINVAL;
	}
	if (target_margin_c < 1 || target_margin_c >= wall_c - 40) {
		pr_err("kernelink: invalid target_margin_c=%d\n", target_margin_c);
		return -EINVAL;
	}
	if (knee_margin_c < 1 ||
	    knee_margin_c >= wall_c - target_margin_c - 40) {
		pr_err("kernelink: invalid knee_margin_c=%d\n", knee_margin_c);
		return -EINVAL;
	}
	if (interval_ms < KI_MIN_INTERVAL_MS)
		interval_ms = KI_MIN_INTERVAL_MS;
	if (interval_ms > KI_MAX_INTERVAL_MS)
		interval_ms = KI_MAX_INTERVAL_MS;
	if (max_step_pct < 1)
		max_step_pct = 1;
	if (max_step_pct > 100)
		max_step_pct = 100;
	if (min_scale < 1)
		min_scale = 1;
	/* Above the 70% mid-point the target->wall segment would increase
	 * frequency as temperature rises; cap it so output stays monotonic. */
	if (min_scale > KI_MAX_MIN_SCALE)
		min_scale = KI_MAX_MIN_SCALE;
	if (startup_delay_ms < 0)
		startup_delay_ms = 0;
	if (startup_delay_ms > 120000)
		startup_delay_ms = 120000;

	ki_zone_count = 0;
	if (zone_list[0]) {
		ki_scan_explicit_zones();
		if (ki_zone_count == 0) {
			pr_warn("kernelink: explicit zones list resolved no zones; falling back to auto scan\n");
			ki_scan_known_zones();
		}
	} else {
		ki_scan_known_zones();
	}
	if (ki_zone_count == 0) {
		pr_err("kernelink: no physical CPU thermal zone found\n");
		return -ENODEV;
	}

	ki_discover_clusters();
	if (ki_cluster_count == 0) {
		pr_err("kernelink: no usable cpufreq policy found\n");
		ki_remove_all_requests();
		ki_remove_all_zones();
		return -ENODEV;
	}

	if (cpufreq_register_notifier(&ki_cpufreq_nb, CPUFREQ_POLICY_NOTIFIER)) {
		pr_warn("kernelink: cpufreq policy notifier unavailable\n");
	} else {
		ki_notifier_registered = 1;
	}

	ki_kobj = kobject_create_and_add("kernelink", kernel_kobj);
	if (!ki_kobj) {
		pr_warn("kernelink: sysfs status unavailable\n");
	} else if (sysfs_create_group(ki_kobj, &ki_attr_group)) {
		kobject_put(ki_kobj);
		ki_kobj = NULL;
	}

	atomic_set(&ki_ready, 1);
	ret = 0;
	pr_info("kernelink: loaded v0.3.3-alpha wall=%dC target_margin=%dC knee_margin=%dC interval=%dms zones=%d clusters=%d\n",
		wall_c, target_margin_c, knee_margin_c, interval_ms,
		ki_zone_count, ki_cluster_count);
	INIT_DELAYED_WORK(&ki_work, ki_work_fn);
	if (enabled)
		schedule_delayed_work(&ki_work, msecs_to_jiffies(startup_delay_ms + interval_ms));
	return ret;
}

static void __exit kernelink_exit(void)
{
	atomic_set(&ki_ready, 0);
	cancel_delayed_work_sync(&ki_work);
	if (ki_notifier_registered) {
		cpufreq_unregister_notifier(&ki_cpufreq_nb,
					    CPUFREQ_POLICY_NOTIFIER);
		ki_notifier_registered = 0;
	}
	if (ki_kobj) {
		sysfs_remove_group(ki_kobj, &ki_attr_group);
		kobject_put(ki_kobj);
		ki_kobj = NULL;
	}
	ki_remove_all_requests();
	ki_remove_all_zones();
	pr_info("kernelink: unloaded, freq_qos requests released\n");
}

module_init(kernelink_init);
module_exit(kernelink_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("DSH, humanquark");
MODULE_DESCRIPTION("KernelInk kernel-space CPU thermal controller (alpha)");
MODULE_VERSION("0.3.3-alpha");
