/* clevo_fan_ctl - inspect/set Clevo EC fan duty via /dev/tuxedo_io. Run with sudo.
 *
 * Commands:
 *   clevo_fan_ctl info          read FANINFO1/2/3 (fan duty + EC temps)
 *   clevo_fan_ctl set <val>     set fan duty, e.g. set 0xFFFFFF = fans 1-3 full speed
 *   clevo_fan_ctl autox <mask>  return fans to EC automatic control (0x0F = all fans)
 *
 * The ioctl numbers are taken verbatim from tuxedo_io_ioctl.h of the
 * tuxedo-keyboard driver (https://github.com/wessel-novacustom/clevo-keyboard,
 * GPL-3.0). They are inlined here so this tool builds standalone, without
 * pointing at /usr/src/<dkms-version-dependent paths>.
 *
 * EC notes (verified on a Hasee Z7-CT7NT / Clevo NH5x_7xRCx, BIOS 1.07.08):
 *   W_CL_FANSPEED (_DSM 0x68): 32-bit arg, low-to-high bytes = fan1..fan4 duty 0-255.
 *   W_CL_FANAUTO  (_DSM 0x69): arg is a MASK, bit0..3 = fan1..4 back to auto.
 *            arg=0 is a NO-OP on this BIOS (common trap) - use 0x0F.
 *   FANINFO1 bytes LE: [fan1 duty, sensor temp, CPU EC temp, 0]
 *   FANINFO2 bytes LE: [fan2 duty, 1, GPU EC temp, 0]
 *   This BIOS never reports fan RPM through this interface.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <sys/ioctl.h>

/* from tuxedo_io_ioctl.h */
#define IOCTL_MAGIC 0xEC
#define MAGIC_READ_CL	IOCTL_MAGIC + 1
#define MAGIC_WRITE_CL	IOCTL_MAGIC + 2
#define R_CL_FANINFO1		_IOR(MAGIC_READ_CL, 0x10, int32_t *)
#define R_CL_FANINFO2		_IOR(MAGIC_READ_CL, 0x11, int32_t *)
#define R_CL_FANINFO3		_IOR(MAGIC_READ_CL, 0x12, int32_t *)
#define W_CL_FANSPEED		_IOW(MAGIC_WRITE_CL, 0x10, int32_t *)
#define W_CL_FANAUTO		_IOW(MAGIC_WRITE_CL, 0x11, int32_t *)

static int fd;
static void do_info(void) {
    const char *names[3] = {"FANINFO1", "FANINFO2", "FANINFO3"};
    unsigned long reqs[3] = {R_CL_FANINFO1, R_CL_FANINFO2, R_CL_FANINFO3};
    for (int i = 0; i < 3; i++) {
        int32_t v = -9999; errno = 0;
        int rc = ioctl(fd, reqs[i], &v);
        uint32_t u = (uint32_t)v;
        printf("%s rc=%d val=0x%08x dec=%d bytesLE=[%u,%u,%u,%u] u16lo=%u u16hi=%u\n",
               names[i], rc, u, v, u & 0xff, (u >> 8) & 0xff, (u >> 16) & 0xff, (u >> 24) & 0xff,
               u & 0xffff, (u >> 16) & 0xffff);
        fflush(stdout);
    }
}
int main(int argc, char **argv) {
    fd = open("/dev/tuxedo_io", O_RDWR);
    if (fd < 0) { perror("open /dev/tuxedo_io"); return 1; }
    if (argc >= 2 && strcmp(argv[1], "info") == 0) {
        do_info();
    } else if (argc >= 3 && strcmp(argv[1], "set") == 0) {
        int32_t v = (int32_t)strtol(argv[2], NULL, 0);
        errno = 0;
        int rc = ioctl(fd, W_CL_FANSPEED, &v);
        printf("W_CL_FANSPEED value=0x%x (%d) rc=%d errno=%d(%s)\n", (uint32_t)v, v, rc, errno, strerror(errno));
        do_info();
    } else if (argc >= 2 && strcmp(argv[1], "auto") == 0) {
        int32_t v = 0; errno = 0;
        int rc = ioctl(fd, W_CL_FANAUTO, &v);
        printf("W_CL_FANAUTO rc=%d errno=%d(%s)\n", rc, errno, strerror(errno));
        do_info();
    } else if (argc >= 3 && strcmp(argv[1], "autox") == 0) {
        int32_t v = (int32_t)strtol(argv[2], NULL, 0); errno = 0;
        int rc = ioctl(fd, W_CL_FANAUTO, &v);
        printf("W_CL_FANAUTO arg=0x%x rc=%d errno=%d(%s)\n", (uint32_t)v, rc, errno, strerror(errno));
        do_info();
    } else {
        fprintf(stderr, "usage: %s info|set <value>|auto|autox <mask>\n", argv[0]); return 2;
    }
    close(fd);
    return 0;
}
