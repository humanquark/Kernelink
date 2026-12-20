/* SPDX-License-Identifier: GPL-2.0 */
#ifndef KERNELINK_MATH_H
#define KERNELINK_MATH_H

/*
 * This value is deliberately equal to FREQ_QOS_MAX_DEFAULT_VALUE (S32_MAX).
 * A freq_qos max request at this value does not constrain cpufreq.
 */
#define KI_CAP_RELEASE 0x7fffffffU

/*
 * Convert a percentage of the cluster's fixed hardware range into an absolute
 * frequency.  Callers must pass the stable cpuinfo range, never the current
 * policy->max (which already contains our own freq_qos request).
 */
static inline unsigned int ki_freq_for_scale(unsigned int hw_min,
					     unsigned int hw_max,
					     int scale_pct,
					     int min_scale)
{
	unsigned long long span;
	unsigned int freq;

	if (hw_max <= hw_min)
		return hw_max;
	if (scale_pct < min_scale)
		scale_pct = min_scale;
	if (scale_pct > 100)
		scale_pct = 100;
	if (scale_pct < 0)
		scale_pct = 0;

	span = (unsigned long long)hw_max - hw_min;
	freq = hw_min + (unsigned int)(span * scale_pct / 100);
	if (freq < hw_min)
		freq = hw_min;
	if (freq > hw_max)
		freq = hw_max;
	return freq;
}

static inline unsigned int ki_limit_step(unsigned int from, unsigned int to,
					 unsigned int hw_min,
					 unsigned int hw_max,
					 int max_step_pct)
{
	long long span, step, next;

	if (hw_max <= hw_min)
		return to;
	if (max_step_pct < 1)
		max_step_pct = 1;
	if (max_step_pct > 100)
		max_step_pct = 100;

	span = (long long)hw_max - hw_min;
	step = span * max_step_pct / 100;
	if (step < 1)
		step = 1;

	next = to;
	if (next > (long long)from + step)
		next = (long long)from + step;
	if (next < (long long)from - step)
		next = (long long)from - step;
	if (next < (long long)hw_min)
		next = hw_min;
	if (next > (long long)hw_max)
		next = hw_max;
	return (unsigned int)next;
}

/*
 * Decide the next module-owned FREQ_QOS_MAX request.
 *
 * hw_min/hw_max are immutable hardware bounds. external_min is the system's
 * requested minimum (our own module never adds a MIN request). external_max is
 * only used as the starting point when a restriction is first applied. The
 * current module request is passed back through cap_active/cap_freq.
 *
 * Returns KI_CAP_RELEASE when the module must not constrain the cluster.
 */
static inline unsigned int ki_next_cap(unsigned int hw_min,
				       unsigned int hw_max,
				       unsigned int external_min,
				       unsigned int external_max,
				       int scale_pct, int min_scale,
				       int max_step_pct,
				       int cap_active,
				       unsigned int cap_freq,
				       int *active_out)
{
	unsigned int want, from, next;

	if (!active_out)
		return KI_CAP_RELEASE;
	*active_out = 0;

	if (hw_max <= hw_min || external_min > hw_max || scale_pct >= 100)
		return KI_CAP_RELEASE;

	want = ki_freq_for_scale(hw_min, hw_max, scale_pct, min_scale);
	if (want < external_min)
		want = external_min;
	if (want < hw_min)
		want = hw_min;
	if (want > hw_max)
		want = hw_max;

	if (cap_active && cap_freq != KI_CAP_RELEASE &&
	    cap_freq >= hw_min && cap_freq <= hw_max) {
		from = cap_freq;
		next = ki_limit_step(from, want, hw_min, hw_max,
				     max_step_pct);
	} else {
		from = external_max;
		if (from < hw_min)
			from = hw_min;
		if (from > hw_max)
			from = hw_max;
		/*
		 * A new cap above the current effective max has no immediate
		 * effect. Do not walk upwards toward it; when the external
		 * limit is later raised, this cap will apply directly.
		 */
		if (want >= from)
			next = want;
		else
			next = ki_limit_step(from, want, hw_min, hw_max,
					     max_step_pct);
	}

	if (next < external_min)
		next = external_min;
	if (next < hw_min)
		next = hw_min;
	if (next > hw_max)
		next = hw_max;

	*active_out = 1;
	return next;
}

#endif /* KERNELINK_MATH_H */
