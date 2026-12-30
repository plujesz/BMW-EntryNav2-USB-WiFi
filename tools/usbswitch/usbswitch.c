/* SPDX-License-Identifier: GPL-3.0-or-later */
/*
 * usbswitch - Eject Realtek virtual driver-CD USB Wi-Fi adapters so they
 * re-enumerate in Wi-Fi mode (e.g. 0bda:1a2b -> 35bc:0108 / 35bc:0100).
 *
 * C port of aleksperic/EntryNav2-CarPlay (usb-wifi/tools/usbswitch/src/main.rs,
 * GPL-3.0-or-later), built with zero external dependencies using Linux usbdevfs.
 *
 * Usage:
 *   usbswitch <port>   Switch one USB device (e.g. usbswitch 3-1)
 *   usbswitch --scan   Scan /sys/bus/usb/devices and switch all supported IDs
 *   usbswitch --list   Print supported mode-switch VID:PID entries
 */

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/usbdevice_fs.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define USB_SYSFS "/sys/bus/usb/devices"

struct switch_id {
    uint16_t vid;
    uint16_t pid;
    const char *desc;
};

/* Strict allowlist: never touch arbitrary USB flash drives or phones. */
static const struct switch_id SWITCH_IDS[] = {
    { 0x0bda, 0x1a2b, "Realtek virtual driver-CD (TX20U / TX20U Nano / RTL88xx/8852xU)" },
    { 0, 0, NULL }
};

static const struct switch_id *find_switch_id(unsigned int vid, unsigned int pid)
{
    const struct switch_id *p;
    for (p = SWITCH_IDS; p->desc != NULL; ++p) {
        if (p->vid == vid && p->pid == pid)
            return p;
    }
    return NULL;
}

static int read_file_trim(const char *path, char *buf, size_t len)
{
    FILE *fp = fopen(path, "r");
    size_t n;
    if (!fp)
        return -1;
    n = fread(buf, 1, len - 1, fp);
    fclose(fp);
    buf[n] = '\0';
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' ' || buf[n - 1] == '\t'))
        buf[--n] = '\0';
    return 0;
}

static int find_bulk_eps(const char *port, unsigned int *ep_out, unsigned int *ep_in)
{
    char dirpath[512];
    DIR *dir;
    struct dirent *de;

    *ep_out = 0;
    *ep_in = 0;

    snprintf(dirpath, sizeof(dirpath), "%s/%s/%s:1.0", USB_SYSFS, port, port);
    dir = opendir(dirpath);
    if (!dir) {
        fprintf(stderr, "usbswitch: cannot open %s: %s\n", dirpath, strerror(errno));
        return -1;
    }
    while ((de = readdir(dir)) != NULL) {
        if (strncmp(de->d_name, "ep_", 3) == 0) {
            unsigned int ep = 0;
            if (sscanf(de->d_name + 3, "%x", &ep) == 1) {
                if (ep & 0x80)
                    *ep_in = ep;
                else
                    *ep_out = ep;
            }
        }
    }
    closedir(dir);

    if (*ep_out == 0 || *ep_in == 0) {
        fprintf(stderr, "usbswitch: bulk endpoints not found on %s (out=0x%x in=0x%x)\n",
                port, *ep_out, *ep_in);
        return -1;
    }
    return 0;
}

static int send_cbw_and_read_csw(int fd, unsigned int ep_out, unsigned int ep_in,
                                 uint32_t tag, const uint8_t cdb[6])
{
    uint8_t cbw[31];
    uint8_t csw[13];
    struct usbdevfs_bulktransfer bt;
    int r;

    memset(cbw, 0, sizeof(cbw));
    cbw[0] = 'U'; cbw[1] = 'S'; cbw[2] = 'B'; cbw[3] = 'C';
    cbw[4] = (uint8_t)(tag & 0xff);
    cbw[5] = (uint8_t)((tag >> 8) & 0xff);
    cbw[6] = (uint8_t)((tag >> 16) & 0xff);
    cbw[7] = (uint8_t)((tag >> 24) & 0xff);
    cbw[14] = 6; /* CBWCB length */
    memcpy(&cbw[15], cdb, 6);

    memset(&bt, 0, sizeof(bt));
    bt.ep = ep_out;
    bt.len = sizeof(cbw);
    bt.timeout = 3000;
    bt.data = cbw;

    r = ioctl(fd, USBDEVFS_BULK, &bt);
    if (r < 0) {
        fprintf(stderr, "usbswitch: cmd 0x%02x bulk out failed: %s\n", cdb[0], strerror(errno));
        return -1;
    }
    printf("usbswitch: cmd 0x%02x sent (%d bytes)\n", cdb[0], r);

    memset(csw, 0, sizeof(csw));
    memset(&bt, 0, sizeof(bt));
    bt.ep = ep_in;
    bt.len = sizeof(csw);
    bt.timeout = 3000;
    bt.data = csw;

    r = ioctl(fd, USBDEVFS_BULK, &bt);
    if (r < 0) {
        /* Eject can drop the device before CSW arrives; report it but do not treat as fatal. */
        printf("usbswitch: cmd 0x%02x status read: %s\n", cdb[0], strerror(errno));
    } else {
        printf("usbswitch: cmd 0x%02x status: %d bytes, code %u\n",
               cdb[0], r, (unsigned int)csw[12]);
    }
    return 0;
}

static int switch_port(const char *port, int refuse_unknown)
{
    char path[512], vbuf[32], pbuf[32], bbuf[32], dbuf[32], devpath[64];
    unsigned int vid = 0, pid = 0, bus = 0, dev = 0, ep_out = 0, ep_in = 0;
    unsigned int ifno = 0;
    const struct switch_id *sid;
    struct usbdevfs_ioctl ioc;
    int fd, rc = 0;

    static const uint8_t cdb_allow_removal[6] = { 0x1e, 0, 0, 0, 0, 0 };
    static const uint8_t cdb_eject[6]         = { 0x1b, 0, 0, 0, 2, 0 };

    snprintf(path, sizeof(path), "%s/%s/idVendor", USB_SYSFS, port);
    if (read_file_trim(path, vbuf, sizeof(vbuf)) != 0)
        return refuse_unknown ? 3 : 0;
    snprintf(path, sizeof(path), "%s/%s/idProduct", USB_SYSFS, port);
    if (read_file_trim(path, pbuf, sizeof(pbuf)) != 0)
        return refuse_unknown ? 3 : 0;

    if (sscanf(vbuf, "%x", &vid) != 1 || sscanf(pbuf, "%x", &pid) != 1)
        return refuse_unknown ? 3 : 0;

    sid = find_switch_id(vid, pid);
    if (!sid) {
        if (refuse_unknown) {
            fprintf(stderr, "usbswitch: refusing: %s is '%04x:%04x', not in allowlist\n",
                    port, vid, pid);
            return 3;
        }
        return 0;
    }

    printf("usbswitch: %s matched %04x:%04x (%s)\n", port, vid, pid, sid->desc);

    if (find_bulk_eps(port, &ep_out, &ep_in) != 0)
        return 4;

    snprintf(path, sizeof(path), "%s/%s/busnum", USB_SYSFS, port);
    if (read_file_trim(path, bbuf, sizeof(bbuf)) != 0 || sscanf(bbuf, "%u", &bus) != 1) {
        fprintf(stderr, "usbswitch: cannot read busnum for %s\n", port);
        return 4;
    }
    snprintf(path, sizeof(path), "%s/%s/devnum", USB_SYSFS, port);
    if (read_file_trim(path, dbuf, sizeof(dbuf)) != 0 || sscanf(dbuf, "%u", &dev) != 1) {
        fprintf(stderr, "usbswitch: cannot read devnum for %s\n", port);
        return 4;
    }

    snprintf(devpath, sizeof(devpath), "/dev/bus/usb/%03u/%03u", bus, dev);
    fd = open(devpath, O_RDWR);
    if (fd < 0) {
        fprintf(stderr, "usbswitch: open %s failed: %s\n", devpath, strerror(errno));
        return 4;
    }

    printf("usbswitch: device %03u/%03u out=0x%x in=0x%x\n", bus, dev, ep_out, ep_in);

    memset(&ioc, 0, sizeof(ioc));
    ioc.ifno = 0;
    ioc.ioctl_code = USBDEVFS_DISCONNECT;
    ioc.data = NULL;
    if (ioctl(fd, USBDEVFS_IOCTL, &ioc) < 0)
        printf("usbswitch: detach: %s\n", strerror(errno));

    if (ioctl(fd, USBDEVFS_CLAIMINTERFACE, &ifno) < 0) {
        fprintf(stderr, "usbswitch: claim interface 0 failed: %s\n", strerror(errno));
        close(fd);
        return 4;
    }

    if (send_cbw_and_read_csw(fd, ep_out, ep_in, 1, cdb_allow_removal) != 0)
        rc = 5;
    if (send_cbw_and_read_csw(fd, ep_out, ep_in, 2, cdb_eject) != 0)
        rc = 5;

    ioctl(fd, USBDEVFS_RELEASEINTERFACE, &ifno);
    close(fd);
    return rc;
}

static int scan_all(void)
{
    DIR *dir = opendir(USB_SYSFS);
    struct dirent *de;
    int switched = 0, errors = 0;

    if (!dir) {
        fprintf(stderr, "usbswitch: cannot open %s: %s\n", USB_SYSFS, strerror(errno));
        return 1;
    }
    while ((de = readdir(dir)) != NULL) {
        if (de->d_name[0] == '.' || strchr(de->d_name, ':') != NULL)
            continue;
        /* Only attempt devices whose VID:PID is in SWITCH_IDS. */
        {
            char path[512], vbuf[32], pbuf[32];
            unsigned int vid = 0, pid = 0;
            snprintf(path, sizeof(path), "%s/%s/idVendor", USB_SYSFS, de->d_name);
            if (read_file_trim(path, vbuf, sizeof(vbuf)) != 0)
                continue;
            snprintf(path, sizeof(path), "%s/%s/idProduct", USB_SYSFS, de->d_name);
            if (read_file_trim(path, pbuf, sizeof(pbuf)) != 0)
                continue;
            if (sscanf(vbuf, "%x", &vid) != 1 || sscanf(pbuf, "%x", &pid) != 1)
                continue;
            if (!find_switch_id(vid, pid))
                continue;
        }
        if (switch_port(de->d_name, 1) == 0)
            switched++;
        else
            errors++;
    }
    closedir(dir);

    if (errors > 0 && switched == 0)
        return 1;
    /* Exit 0 whether 0 or N devices were switched; print count for callers. */
    printf("usbswitch: switched=%d errors=%d\n", switched, errors);
    return 0;
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "usage: usbswitch <port e.g. 3-1> | --scan | --list\n");
        return 2;
    }
    if (strcmp(argv[1], "--list") == 0) {
        const struct switch_id *p;
        for (p = SWITCH_IDS; p->desc != NULL; ++p)
            printf("%04x:%04x\t%s\n", p->vid, p->pid, p->desc);
        return 0;
    }
    if (strcmp(argv[1], "--scan") == 0)
        return scan_all();
    return switch_port(argv[1], 1);
}
