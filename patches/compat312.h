/* SPDX-License-Identifier: GPL-2.0 */
/*
 * Linux 3.12.25-FR21.0 build shims for modern Realtek out-of-tree drivers (e.g. rtl8852bu).
 * Adapted from aleksperic/EntryNav2-CarPlay (usb-wifi/drivers/compat312.h, GPL-2.0).
 */
#ifndef COMPAT312_H
#define COMPAT312_H

#include <linux/version.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/string.h>
#include <linux/ktime.h>
#include <linux/hrtimer.h>
#include <linux/time.h>

#ifndef IEEE80211_RADIOTAP_CODING_LDPC_USER0
#define IEEE80211_RADIOTAP_CODING_LDPC_USER0 0x01
#endif

static inline ssize_t compat_strscpy(char *d, const char *s, size_t n)
{
	size_t l = strlcpy(d, s, n);
	return l >= n ? -7 /* -E2BIG */ : (ssize_t)l;
}
#define strscpy compat_strscpy

static inline ktime_t compat_ktime_get_raw(void)
{
	struct timespec ts;
	getrawmonotonic(&ts);
	return timespec_to_ktime(ts);
}
#define ktime_get_raw compat_ktime_get_raw

#endif
