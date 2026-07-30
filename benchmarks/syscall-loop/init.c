// SPDX-License-Identifier: MIT
#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <linux/reboot.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

#define INPUT_SIZE 16384
#define WRITE_ITERATIONS 1024

struct lucid_fuzz_input {
	volatile uint8_t signature[16];
	volatile uint64_t input_len;
	uint8_t input[INPUT_SIZE];
};

static struct lucid_fuzz_input fuzz_input
	__attribute__((aligned(4096)));

static void fail(const char *operation)
{
	printf("LUCID_SYSCALL_BENCH: FAIL: %s: errno=%d (%s)\n",
	       operation, errno, strerror(errno));
	reboot(LINUX_REBOOT_CMD_RESTART);
	for (;;)
		pause();
}

static void initialize_input(void)
{
	volatile uint64_t *signature = (volatile uint64_t *)fuzz_input.signature;
	uint64_t mask;
	size_t i;

	/*
	 * Lucid searches guest RAM for these 16 bytes and expects the input length
	 * and buffer at offsets 0x10 and 0x18. Derive the signature at runtime so
	 * its complete literal does not also occur in the static executable.
	 */
	fuzz_input.input_len = INPUT_SIZE;
	mask = fuzz_input.input_len;
	signature[0] = 0x44552d444943154cULL ^ mask;
	signature[1] = 0x3148434e45426d50ULL ^ mask;

	for (i = 0; i < INPUT_SIZE; i++)
		fuzz_input.input[i] = (uint8_t)(i * 131U + 17U);
}

int main(void)
{
	ssize_t written;
	size_t iteration;
	int null_fd;

	setvbuf(stdout, NULL, _IONBF, 0);
	printf("LUCID_SYSCALL_BENCH: booted\n");

	/*
	 * Create and open the benchmark endpoint before the snapshot so each
	 * fuzzing iteration measures only the repeatable write syscall path.
	 */
	if (mkdir("/dev", 0755) < 0 && errno != EEXIST)
		fail("create /dev");
	if (mknod("/dev/null", S_IFCHR | 0666, makedev(1, 3)) < 0 &&
	    errno != EEXIST)
		fail("create /dev/null");

	null_fd = open("/dev/null", O_WRONLY);
	if (null_fd < 0)
		fail("open /dev/null");

	initialize_input();
	printf("LUCID_SYSCALL_BENCH: ready for snapshot\n");

	/* The sole snapshot is immediately before the benchmarked kernel path. */
	asm volatile("xchgw %%dx, %%dx" ::: "memory");

	/*
	 * Exercise a fixed, nonblocking user-to-kernel-to-user path. /dev/null
	 * accepts the fuzz buffer as read-only data while deliberately ignoring
	 * its contents, so mutations cannot alter the amount of benchmark work.
	 */
	for (iteration = 0; iteration < WRITE_ITERATIONS; iteration++) {
		written = write(null_fd, fuzz_input.input, INPUT_SIZE);
		if (written != INPUT_SIZE)
			fail("write did not consume the complete fuzz input");
	}

	/* Every successful iteration returns here before the sole reset. */
	asm volatile("xchgw %%bx, %%bx" ::: "memory");

	printf("LUCID_SYSCALL_BENCH: PASS: %u fixed-size writes completed\n",
	       WRITE_ITERATIONS);
	reboot(LINUX_REBOOT_CMD_RESTART);
	for (;;)
		pause();
}
