// SPDX-License-Identifier: MIT
#define _GNU_SOURCE

#include <errno.h>
#include <linux/reboot.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/reboot.h>
#include <sys/syscall.h>
#include <unistd.h>

#define LUCID_REGRESSION_SYSCALL 470
#define INPUT_SIZE 96

static const uint8_t correct_input[INPUT_SIZE] = {
	[0] = 0xef, [1] = 0xbe, [2] = 0xad, [3] = 0xde,
	[4] = 0x37, [5] = 0x13, [6] = 0x37, [7] = 0x13,
	[8] = 0xef, [9] = 0xbe, [10] = 0xad, [11] = 0xde,
	[12] = 0xef, [13] = 0xbe, [14] = 0xad, [15] = 0xde,
	[24] = 0xef, [25] = 0xcd, [26] = 0xab, [27] = 0x89,
	[28] = 0x67, [29] = 0x45, [30] = 0x23, [31] = 0x01,
	[40] = 0xbe, [41] = 0xba, [42] = 0xfe, [43] = 0xca,
	[44] = 0x0d, [45] = 0xf0, [46] = 0xad, [47] = 0x0b,
	[56] = 0x0d, [57] = 0xf0, [58] = 0xad, [59] = 0x8b,
	[60] = 0xce, [61] = 0xfa, [62] = 0xed, [63] = 0xfe,
	[72] = 0xfe, [73] = 0xca, [74] = 0xde, [75] = 0xc0,
	[76] = 0x0d, [77] = 0xd0, [78] = 0x01, [79] = 0xc0,
	[88] = 0x11, [89] = 0x20, [90] = 0x3f, [91] = 0x4e,
	[92] = 0x5d, [93] = 0x6c, [94] = 0x7b, [95] = 0x8a,
};

static void finish(void)
{
	sync();
	reboot(LINUX_REBOOT_CMD_RESTART);
	for (;;)
		pause();
}

int main(int argc, char **argv)
{
	uint8_t input[INPUT_SIZE];
	size_t input_len = INPUT_SIZE;
	const char *mode = argc > 1 ? argv[1] : "seed";
	long result;

	memset(input, 'A', sizeof(input));

	if (!strcmp(mode, "short")) {
		input_len = 32;
	} else if (!strcmp(mode, "partial")) {
		memcpy(input, correct_input, 32);
	} else if (!strcmp(mode, "indirect")) {
		memcpy(input, correct_input, sizeof(input));
		input[16] = 1;
	} else if (!strcmp(mode, "correct")) {
		memcpy(input, correct_input, sizeof(input));
	} else if (strcmp(mode, "seed")) {
		dprintf(STDERR_FILENO, "unknown test mode: %s\n", mode);
		finish();
	}

	dprintf(STDOUT_FILENO,
		"LUCID_INIT: invoking syscall %d mode=%s input_len=%zu\n",
		LUCID_REGRESSION_SYSCALL, mode, input_len);
	result = syscall(LUCID_REGRESSION_SYSCALL, input, input_len);
	dprintf(STDOUT_FILENO, "LUCID_INIT: syscall returned %ld errno=%d\n",
		result, errno);
	finish();
}
