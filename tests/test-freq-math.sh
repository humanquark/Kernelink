#!/bin/sh
# Host-side regression tests for the freq_qos cap state machine.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=${TMPDIR:-/tmp}/ki-freq-math.$$
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/test.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include "kernelink_math.h"

static void expect_eq(const char *name, unsigned int got, unsigned int want)
{
	if (got != want) {
		fprintf(stderr, "FAIL %s: got %u, want %u\n", name, got, want);
		exit(1);
	}
	printf("ok %s\n", name);
}

static unsigned int submit(unsigned int hw_min, unsigned int hw_max,
			   unsigned int external_min, unsigned int external_max,
			   int scale, int *active, unsigned int *cap)
{
	unsigned int req;

	req = ki_next_cap(hw_min, hw_max, external_min, external_max,
			  scale, 25, 15, *active, *cap, active);
	*cap = req;
	return req;
}

int main(void)
{
	const unsigned int hw_min = 384000, hw_max = 3532800;
	const unsigned int external_min = 556800;
	unsigned int target, cap, req;
	int active;
	int i;

	/* At 100% the module must release all of its own constraints. */
	active = 1;
	cap = 960000;
	req = ki_next_cap(hw_min, hw_max, external_min, 960000,
			  100, 25, 15, 1, cap, &active);
	expect_eq("scale100 releases request", req, KI_CAP_RELEASE);
	expect_eq("scale100 clears active", (unsigned int)active, 0);

	/* A lower scale is based only on the fixed hardware range. */
	target = ki_freq_for_scale(hw_min, hw_max, 65, 25);
	active = 0;
	cap = KI_CAP_RELEASE;
	req = submit(hw_min, hw_max, external_min, 960000, 65, &active, &cap);
	expect_eq("low external max does not change target", req, target);
	expect_eq("restriction becomes active", (unsigned int)active, 1);

	/* Raising Scene/vendor max while limiting must not lower the target. */
	req = submit(hw_min, hw_max, external_min, hw_max, 65, &active, &cap);
	expect_eq("module cap survives external max raise", req, target);

	/*
	 * Simulate repeated updates while the effective policy max equals our
	 * own request.  The cap must converge to the fixed target and stay there,
	 * never ratchet toward the current effective maximum.
	 */
	active = 0;
	cap = KI_CAP_RELEASE;
	req = hw_max;
	for (i = 0; i < 64; i++)
		req = submit(hw_min, hw_max, external_min, req, 65, &active, &cap);
	expect_eq("ratchet simulation converged", cap, target);

	/* Cooling must immediately release the request again. */
	req = submit(hw_min, hw_max, external_min, target, 100, &active, &cap);
	expect_eq("cooling releases request", req, KI_CAP_RELEASE);
	expect_eq("cooling clears active", (unsigned int)active, 0);

	/* Re-applying uses the hardware range, not the released effective max. */
	req = submit(hw_min, hw_max, external_min, 960000, 65, &active, &cap);
	expect_eq("reapply after release keeps target", req, target);

	/* The module must not request below the system's active minimum. */
	active = 0;
	cap = KI_CAP_RELEASE;
	req = submit(hw_min, hw_max, 2700000, 3000000, 25, &active, &cap);
	expect_eq("external minimum is respected", req, 2700000);

	/* Invalid hardware data must fail safe without installing a cap. */
	active = 1;
	cap = 960000;
	req = ki_next_cap(0, 0, external_min, 960000, 65, 25, 15,
			  1, cap, &active);
	expect_eq("invalid hardware range releases", req, KI_CAP_RELEASE);
	expect_eq("invalid hardware range inactive", (unsigned int)active, 0);

	/* Step limiting uses the full hardware span, not a shrinking span. */
	req = ki_limit_step(hw_max, hw_min, hw_min, hw_max, 15);
	expect_eq("step uses hardware span", req,
		  hw_max - (unsigned int)((hw_max - hw_min) * 15ULL / 100));

	printf("freq math tests passed\n");
	return 0;
}
EOF

${CC:-cc} -std=c99 -Wall -Wextra -Werror -I "$ROOT/kernel" \
	"$TMP/test.c" -o "$TMP/test"
"$TMP/test"
