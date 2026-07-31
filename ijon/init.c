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

#define LUCID_IJON_SYSCALL 470
#define INPUT_SIZE 96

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
		input[0] = 0x13;
		input[4] = 0x37;
		input[8] = 0xc0;
		input[12] = 0xde;
	} else if (!strcmp(mode, "correct")) {
		input[0] = 0x13;
		input[4] = 0x37;
		input[8] = 0xc0;
		input[12] = 0xde;
		input[16] = 0x42;
	} else if (strcmp(mode, "seed")) {
		dprintf(STDERR_FILENO, "unknown test mode: %s\n", mode);
		finish();
	}

	dprintf(STDOUT_FILENO,
		"LUCID_IJON_INIT: invoking syscall %d mode=%s input_len=%zu\n",
		LUCID_IJON_SYSCALL, mode, input_len);
	errno = 0;
	result = syscall(LUCID_IJON_SYSCALL, input, input_len);
	dprintf(STDOUT_FILENO,
		"LUCID_IJON_INIT: syscall returned %ld errno=%d\n",
		result, errno);
	finish();
}
