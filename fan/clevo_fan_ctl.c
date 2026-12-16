/* clevo_fan_ctl - inspect/set Clevo EC fan duty via /dev/tuxedo_io. Run with sudo.
 *
 * Commands:
 *   clevo_fan_ctl info             hardware check + FANINFO1/2/3 (fan duty, EC temps)
 *   clevo_fan_ctl set <duty> [-f]  set duty 0-255 on all fans at once, e.g. set 255
 *   clevo_fan_ctl setraw <value>   raw 32-bit argument, low-to-high bytes = fan1..fan4,
 *                                  e.g. setraw 0xFFFFFF = fans 1-3 full speed, fan 4 off
 *   clevo_fan_ctl auto             return all fans to EC automatic control (mask 0x0F)
 *   clevo_fan_ctl autox <mask>     return the fans in bit0..3 to EC automatic control
 *
 * `set` refuses duties below MIN_SAFE_DUTY unless -f is given: on the NH5x EC 76 is
 * the idle level and below it the fan may stop. `setraw` only warns.
 * Exit codes: 0 ok, 1 device/ioctl error, 2 usage error.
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
 *   R_HWCHECK_CL tells whether a Clevo interface (clevo_acpi / clevo_wmi) is
 *   active; without one the FANINFO values are meaningless zeros.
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
#define R_HWCHECK_CL		_IOR(IOCTL_MAGIC, 0x05, int32_t *)
#define R_CL_FANINFO1		_IOR(MAGIC_READ_CL, 0x10, int32_t *)
#define R_CL_FANINFO2		_IOR(MAGIC_READ_CL, 0x11, int32_t *)
#define R_CL_FANINFO3		_IOR(MAGIC_READ_CL, 0x12, int32_t *)
#define W_CL_FANSPEED		_IOW(MAGIC_WRITE_CL, 0x10, int32_t *)
#define W_CL_FANAUTO		_IOW(MAGIC_WRITE_CL, 0x11, int32_t *)

/* On the NH5x EC 76 is the idle duty; lower values may stop the fan. */
#define MIN_SAFE_DUTY 76
#define ALL_FANS_AUTO 0x0F

static int fd;

static void usage(const char *prog)
{
    fprintf(stderr,
        "usage: %s info\n"
        "       %s set <duty 0-255> [-f]   all fans to this duty\n"
        "       %s setraw <value>          raw arg: bytes low-to-high = fan1..fan4\n"
        "       %s auto                    all fans back to EC automatic control\n"
        "       %s autox <mask 0x0-0xF>    fans in bit0..3 back to EC automatic control\n",
        prog, prog, prog, prog, prog);
}

/* strict strtol: base 0 (dec/hex/oct), rejects garbage and trailing characters */
static int parse_long(const char *s, long *out)
{
    char *end;
    errno = 0;
    long v = strtol(s, &end, 0);
    if (errno != 0 || end == s || *end != '\0')
        return -1;
    *out = v;
    return 0;
}

/* 1 = a Clevo control interface (clevo_acpi / clevo_wmi) is active, 0 = none, -1 = ioctl error */
static int clevo_interface_active(void)
{
    int32_t v = 0;
    if (ioctl(fd, R_HWCHECK_CL, &v) != 0)
        return -1;
    return v != 0;
}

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
    int32_t value = 0;
    unsigned long req;
    const char *what;
    long n;
    int rc, status = 0;

    fd = open("/dev/tuxedo_io", O_RDWR);
    if (fd < 0) { perror("open /dev/tuxedo_io"); return 1; }

    if (argc == 2 && strcmp(argv[1], "info") == 0) {
        int active = clevo_interface_active();
        if (active < 0) {
            perror("ioctl R_HWCHECK_CL");
            status = 1;
        } else if (active == 0) {
            fprintf(stderr, "no Clevo interface active (is clevo_acpi or clevo_wmi loaded?)\n");
            status = 1;
        }
        do_info();
        close(fd);
        return status;
    }

    if (argc >= 2 && strcmp(argv[1], "set") == 0) {
        int force = argc == 4 && strcmp(argv[3], "-f") == 0;
        if ((argc != 3 && !force) || parse_long(argv[2], &n) != 0 || n < 0 || n > 255) {
            usage(argv[0]); close(fd); return 2;
        }
        if (n < MIN_SAFE_DUTY && !force) {
            fprintf(stderr, "refusing duty %ld: below %d the fan may stop. Use \"set %ld -f\" to override.\n",
                    n, MIN_SAFE_DUTY, n);
            close(fd);
            return 2;
        }
        value = (int32_t)(n | (n << 8) | (n << 16));
        req = W_CL_FANSPEED; what = "W_CL_FANSPEED";
    } else if (argc == 3 && strcmp(argv[1], "setraw") == 0) {
        if (parse_long(argv[2], &n) != 0 || n < 0 || n > 0xFFFFFFFFL) {
            usage(argv[0]); close(fd); return 2;
        }
        value = (int32_t)(uint32_t)n;
        if ((n & 0xff) < MIN_SAFE_DUTY || ((n >> 8) & 0xff) < MIN_SAFE_DUTY || ((n >> 16) & 0xff) < MIN_SAFE_DUTY)
            fprintf(stderr, "warning: a fan duty below %d may stop that fan\n", MIN_SAFE_DUTY);
        req = W_CL_FANSPEED; what = "W_CL_FANSPEED";
    } else if (argc == 2 && strcmp(argv[1], "auto") == 0) {
        value = ALL_FANS_AUTO;
        req = W_CL_FANAUTO; what = "W_CL_FANAUTO";
    } else if (argc == 3 && strcmp(argv[1], "autox") == 0) {
        if (parse_long(argv[2], &n) != 0 || n < 0 || n > 0xF) {
            usage(argv[0]); close(fd); return 2;
        }
        if (n == 0)
            fprintf(stderr, "note: mask 0 selects no fan, so this does nothing\n");
        value = (int32_t)n;
        req = W_CL_FANAUTO; what = "W_CL_FANAUTO";
    } else {
        usage(argv[0]); close(fd); return 2;
    }

    errno = 0;
    rc = ioctl(fd, req, &value);
    printf("%s value=0x%x (%d) rc=%d errno=%d(%s)\n", what, (uint32_t)value, value, rc, errno, strerror(errno));
    do_info();
    close(fd);
    return rc != 0 ? 1 : 0;
}
