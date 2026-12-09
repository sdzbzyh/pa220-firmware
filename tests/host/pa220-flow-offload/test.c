// SPDX-License-Identifier: GPL-2.0
/*
 * Host test for drivers/staging/octeon/ethernet-flow-pkt.h (kernel patch
 * 966): parse frames, apply the flow rewrite, and check the result against
 * checksums computed from scratch.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <arpa/inet.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef uint16_t __be16;
typedef uint32_t __be32;
typedef uint16_t __sum16;
typedef uint32_t __wsum;

static u16 get_unaligned_be16(const void *p)
{
	const u8 *b = p;

	return b[0] << 8 | b[1];
}

static void put_unaligned_be16(u16 v, void *p)
{
	u8 *b = p;

	b[0] = v >> 8;
	b[1] = v;
}

/* the kernel's generic one's complement helpers (lib/checksum.c) */
static __wsum csum_add(__wsum a, __wsum b)
{
	u32 r = a + b;

	return r + (r < b);
}

static __wsum csum_sub(__wsum a, __wsum b)
{
	return csum_add(a, ~b);
}

static __sum16 csum_fold(__wsum s)
{
	u32 sum = s;

	sum = (sum & 0xffff) + (sum >> 16);
	sum = (sum & 0xffff) + (sum >> 16);
	return (u16)~sum;
}

static __wsum csum_unfold(__sum16 n)
{
	return n;
}

/* sum of 16-bit words in memory order, as the kernel's csum_partial() */
static __wsum csum_partial(const void *buf, int len, __wsum sum)
{
	const u8 *p = buf;
	u64 s = sum;
	int i;

	for (i = 0; i + 1 < len; i += 2) {
		u16 w;

		memcpy(&w, p + i, 2);
		s += w;
	}
	if (len & 1) {
		u16 w = 0;

		memcpy(&w, p + len - 1, 1);
		s += w;
	}
	while (s >> 32)
		s = (s & 0xffffffff) + (s >> 32);
	return (u32)s;
}

#include "ethernet-flow-pkt.h"

static int fails, oks;

#define CHECK(c, msg) do { \
	if (c) { oks++; printf("ok   %s\n", msg); } \
	else { fails++; printf("FAIL %s (line %d)\n", msg, __LINE__); } \
} while (0)

/* full checksum of a buffer, network order result as stored in headers */
static u16 fold_be(u64 s)
{
	while (s >> 16)
		s = (s & 0xffff) + (s >> 16);
	return ~s & 0xffff;
}

static u64 sum_be(const u8 *p, int len)
{
	u64 s = 0;
	int i;

	for (i = 0; i + 1 < len; i += 2)
		s += p[i] << 8 | p[i + 1];
	if (len & 1)
		s += p[len - 1] << 8;
	return s;
}

static int ip4_csum_ok(const u8 *ip)
{
	return fold_be(sum_be(ip, 20)) == 0;
}

static int l4_csum_ok(const u8 *l3, int family, int proto)
{
	const u8 *l4;
	int l4len;
	u64 s;

	if (family == 4) {
		l4 = l3 + 20;
		l4len = get_unaligned_be16(l3 + 2) - 20;
		s = sum_be(l3 + 12, 8);
	} else {
		l4 = l3 + 40;
		l4len = get_unaligned_be16(l3 + 4);
		s = sum_be(l3 + 8, 32);
	}
	s += proto + l4len + sum_be(l4, l4len);
	return fold_be(s) == 0;
}

static void set_l4_csum(u8 *l3, int family, int proto)
{
	u8 *l4;
	int l4len, off = proto == COF_PROTO_TCP ? 16 : 6;
	u64 s;

	if (family == 4) {
		l4 = l3 + 20;
		l4len = get_unaligned_be16(l3 + 2) - 20;
		s = sum_be(l3 + 12, 8);
	} else {
		l4 = l3 + 40;
		l4len = get_unaligned_be16(l3 + 4);
		s = sum_be(l3 + 8, 32);
	}
	l4[off] = l4[off + 1] = 0;
	s += proto + l4len + sum_be(l4, l4len);
	put_unaligned_be16(fold_be(s), l4 + off);
	if (proto == COF_PROTO_UDP && !l4[off] && !l4[off + 1])
		l4[off] = l4[off + 1] = 0xff;
}

static const u8 mac_router[6] = { 0x00, 0x1b, 0x17, 0x00, 0x01, 0x10 };
static const u8 mac_host[6] = { 0x02, 0x11, 0x22, 0x33, 0x44, 0x55 };
static const u8 mac_gw[6] = { 0x02, 0xaa, 0xbb, 0xcc, 0xdd, 0xee };
static const u8 mac_wan[6] = { 0x00, 0x1b, 0x17, 0x00, 0x01, 0x11 };

/*
 * Build a frame at buf + 184 (the OCTEON first-buffer skip), optionally
 * VLAN tagged and/or in a PPPoE session. Returns the frame start.
 */
static u8 *mkframe(u8 *buf, unsigned int *len, int family, int proto,
		   int vlan, int pppoe_sid, int payload, int ttl,
		   const char *src, const char *dst, u16 sport, u16 dport,
		   u8 tcpflags, int pad)
{
	u8 *f = buf + 184, *h = f, *l3, *l4;
	int l4len = (proto == COF_PROTO_TCP ? 20 : 8) + payload;
	int l3len = (family == 4 ? 20 : 40) + l4len;
	int i;

	memset(buf, 0, 2048);
	memcpy(h, mac_router, 6);
	memcpy(h + 6, mac_host, 6);
	h += 12;
	if (vlan) {
		put_unaligned_be16(COF_ETH_P_8021Q, h);
		put_unaligned_be16(vlan, h + 2);
		h += 4;
	}
	if (pppoe_sid) {
		put_unaligned_be16(COF_ETH_P_PPP_SES, h);
		h[2] = 0x11;
		h[3] = 0;
		put_unaligned_be16(pppoe_sid, h + 4);
		put_unaligned_be16(l3len + 2, h + 6);
		put_unaligned_be16(family == 4 ? COF_PPP_IP : COF_PPP_IPV6,
				   h + 8);
		h += 10;
	} else {
		put_unaligned_be16(family == 4 ? COF_ETH_P_IP : COF_ETH_P_IPV6,
				   h);
		h += 2;
	}
	l3 = h;
	if (family == 4) {
		l3[0] = 0x45;
		put_unaligned_be16(l3len, l3 + 2);
		put_unaligned_be16(0x1234, l3 + 4);
		put_unaligned_be16(0x4000, l3 + 6);	/* DF */
		l3[8] = ttl;
		l3[9] = proto;
		inet_pton(AF_INET, src, l3 + 12);
		inet_pton(AF_INET, dst, l3 + 16);
		put_unaligned_be16(fold_be(sum_be(l3, 20)), l3 + 10);
		l4 = l3 + 20;
	} else {
		l3[0] = 0x60;
		put_unaligned_be16(l4len, l3 + 4);
		l3[6] = proto;
		l3[7] = ttl;
		inet_pton(AF_INET6, src, l3 + 8);
		inet_pton(AF_INET6, dst, l3 + 24);
		l4 = l3 + 40;
	}
	put_unaligned_be16(sport, l4);
	put_unaligned_be16(dport, l4 + 2);
	if (proto == COF_PROTO_TCP) {
		put_unaligned_be16(0x0102, l4 + 4);
		l4[12] = 0x50;
		l4[13] = tcpflags;
		put_unaligned_be16(0xffff, l4 + 14);
		for (i = 0; i < payload; i++)
			l4[20 + i] = i * 7 + 3;
	} else {
		put_unaligned_be16(l4len, l4 + 4);
		for (i = 0; i < payload; i++)
			l4[8 + i] = i * 13 + 1;
	}
	set_l4_csum(l3, family, proto);
	*len = (l3 - f) + l3len + pad;
	return f;
}

static void act_init(struct cof_act *a, const struct cof_key *k)
{
	memset(a, 0, sizeof(*a));
	memcpy(a->h_dest, mac_gw, 6);
	memcpy(a->h_source, mac_wan, 6);
	memcpy(a->saddr, k->saddr, sizeof(a->saddr));
	memcpy(a->daddr, k->daddr, sizeof(a->daddr));
	a->sport = k->sport;
	a->dport = k->dport;
}

static void set_addr(__be32 *a, const char *s, int family)
{
	memset(a, 0, 16);
	inet_pton(family == 4 ? AF_INET : AF_INET6, s, a);
}

/* run one forwarding case; returns the new frame */
static u8 *fwd(const char *name, u8 *buf, int family, int proto,
	       int in_vlan, int in_sid, const char *src, const char *dst,
	       u16 sport, u16 dport, const char *nsrc, const char *ndst,
	       u16 nsport, u16 ndport, int out_vlan, int out_sid, int zero_udp,
	       unsigned int *newlen, struct cof_pkt *p)
{
	struct cof_key k;
	struct cof_act a;
	unsigned int len;
	u8 *f, *n, *l3, *l4;
	char msg[160];
	int r, ttl = 64;

	f = mkframe(buf, &len, family, proto, in_vlan, in_sid, 37, ttl,
		    src, dst, sport, dport, 0x10, 6);
	if (zero_udp) {
		u8 *u = f + (len - 6) - 8 - 37;

		u[6] = u[7] = 0;
	}
	r = cof_parse(f, len, p, &k);
	snprintf(msg, sizeof(msg), "%s: parse", name);
	CHECK(r == COF_OK, msg);
	snprintf(msg, sizeof(msg), "%s: key", name);
	CHECK(k.family == family && k.proto == proto && k.vlan == in_vlan &&
	      ntohs(k.sport) == sport && ntohs(k.dport) == dport &&
	      p->pppoe == !!in_sid && p->pppoe_sid == in_sid, msg);

	act_init(&a, &k);
	if (nsrc)
		set_addr(a.saddr, nsrc, family);
	if (ndst)
		set_addr(a.daddr, ndst, family);
	if (nsport)
		a.sport = htons(nsport);
	if (ndport)
		a.dport = htons(ndport);
	if (out_vlan) {
		a.push_vlan = 1;
		a.vlan = out_vlan;
	}
	if (out_sid) {
		a.push_pppoe = 1;
		a.pppoe_sid = out_sid;
	}
	cof_act_diffs(&a, &k);
	snprintf(msg, sizeof(msg), "%s: nat flag", name);
	CHECK(a.nat == !!(nsrc || ndst || nsport || ndport), msg);

	n = cof_rewrite(&a, p, family, proto, newlen);
	snprintf(msg, sizeof(msg), "%s: headroom", name);
	CHECK(n >= buf && n + *newlen <= buf + 2048, msg);

	snprintf(msg, sizeof(msg), "%s: ethernet header", name);
	CHECK(!memcmp(n, mac_gw, 6) && !memcmp(n + 6, mac_wan, 6), msg);
	l3 = n + 12;
	if (out_vlan) {
		snprintf(msg, sizeof(msg), "%s: vlan tag", name);
		CHECK(get_unaligned_be16(l3) == COF_ETH_P_8021Q &&
		      get_unaligned_be16(l3 + 2) == out_vlan, msg);
		l3 += 4;
	}
	if (out_sid) {
		snprintf(msg, sizeof(msg), "%s: pppoe header", name);
		CHECK(get_unaligned_be16(l3) == COF_ETH_P_PPP_SES &&
		      l3[2] == 0x11 && l3[3] == 0 &&
		      get_unaligned_be16(l3 + 4) == out_sid &&
		      get_unaligned_be16(l3 + 6) == p->l3len + 2 &&
		      get_unaligned_be16(l3 + 8) ==
		      (family == 4 ? COF_PPP_IP : COF_PPP_IPV6), msg);
		l3 += 10;
	} else {
		snprintf(msg, sizeof(msg), "%s: ethertype", name);
		CHECK(get_unaligned_be16(l3) ==
		      (family == 4 ? COF_ETH_P_IP : COF_ETH_P_IPV6), msg);
		l3 += 2;
	}
	snprintf(msg, sizeof(msg), "%s: ip header in place", name);
	CHECK(l3 == p->l3 && *newlen == (unsigned int)(l3 - n) + p->l3len,
	      msg);

	l4 = l3 + (family == 4 ? 20 : 40);
	if (family == 4) {
		snprintf(msg, sizeof(msg), "%s: ttl and ip checksum", name);
		CHECK(l3[8] == ttl - 1 && ip4_csum_ok(l3), msg);
		if (nsrc || ndst) {
			u8 e[8];

			inet_pton(AF_INET, nsrc ? nsrc : src, e);
			inet_pton(AF_INET, ndst ? ndst : dst, e + 4);
			snprintf(msg, sizeof(msg), "%s: addresses", name);
			CHECK(!memcmp(l3 + 12, e, 8), msg);
		}
	} else {
		snprintf(msg, sizeof(msg), "%s: hop limit", name);
		CHECK(l3[7] == ttl - 1, msg);
		if (nsrc || ndst) {
			u8 e[32];

			inet_pton(AF_INET6, nsrc ? nsrc : src, e);
			inet_pton(AF_INET6, ndst ? ndst : dst, e + 16);
			snprintf(msg, sizeof(msg), "%s: addresses", name);
			CHECK(!memcmp(l3 + 8, e, 32), msg);
		}
	}
	snprintf(msg, sizeof(msg), "%s: ports", name);
	CHECK(get_unaligned_be16(l4) == (nsport ? nsport : sport) &&
	      get_unaligned_be16(l4 + 2) == (ndport ? ndport : dport), msg);
	if (zero_udp) {
		snprintf(msg, sizeof(msg), "%s: udp checksum stays 0", name);
		CHECK(!l4[6] && !l4[7], msg);
	} else {
		snprintf(msg, sizeof(msg), "%s: l4 checksum", name);
		CHECK(l4_csum_ok(l3, family, proto), msg);
	}
	return n;
}

int main(void)
{
	static u8 buf[2048];
	struct cof_pkt p;
	struct cof_key k;
	unsigned int len, nl;
	u8 *f;
	int i;

	/* key layout: hashed with jhash2 and compared with memcmp */
	CHECK(sizeof(struct cof_key) % 4 == 0, "key is a whole number of u32");

	/* LAN -> WAN, IPv4 TCP, SNAT (masquerade) */
	fwd("v4 tcp snat", buf, 4, COF_PROTO_TCP, 0, 0,
	    "192.168.1.100", "203.0.113.9", 51000, 443,
	    "198.51.100.2", NULL, 61001, 0, 0, 0, 0, &nl, &p);
	/* WAN -> LAN reply, IPv4 TCP, DNAT back */
	fwd("v4 tcp dnat", buf, 4, COF_PROTO_TCP, 0, 0,
	    "203.0.113.9", "198.51.100.2", 443, 61001,
	    NULL, "192.168.1.100", 0, 51000, 0, 0, 0, &nl, &p);
	/* port forward: DNAT address and port */
	fwd("v4 udp port forward", buf, 4, COF_PROTO_UDP, 0, 0,
	    "203.0.113.50", "198.51.100.2", 40000, 1194,
	    NULL, "192.168.1.20", 0, 11940, 0, 0, 0, &nl, &p);
	/* UDP without checksum keeps it disabled */
	fwd("v4 udp no checksum", buf, 4, COF_PROTO_UDP, 0, 0,
	    "192.168.1.100", "203.0.113.9", 5000, 53,
	    "198.51.100.2", NULL, 0, 0, 0, 0, 1, &nl, &p);
	/* plain routing, no NAT */
	fwd("v4 routed", buf, 4, COF_PROTO_TCP, 0, 0,
	    "10.0.0.5", "10.1.0.7", 1234, 22,
	    NULL, NULL, 0, 0, 0, 0, 0, &nl, &p);
	/* LAN -> PPPoE WAN (push session), and VLAN WAN */
	fwd("v4 to pppoe", buf, 4, COF_PROTO_TCP, 0, 0,
	    "192.168.1.100", "203.0.113.9", 51000, 443,
	    "198.51.100.2", NULL, 61001, 0, 0, 0x1a2b, 0, &nl, &p);
	fwd("v4 from pppoe", buf, 4, COF_PROTO_TCP, 0, 0x1a2b,
	    "203.0.113.9", "198.51.100.2", 443, 61001,
	    NULL, "192.168.1.100", 0, 51000, 0, 0, 0, &nl, &p);
	fwd("v4 to pppoe over vlan", buf, 4, COF_PROTO_UDP, 0, 0,
	    "192.168.1.100", "203.0.113.9", 5000, 4500,
	    "198.51.100.2", NULL, 0, 0, 7, 0x0001, 0, &nl, &p);
	fwd("v4 from pppoe over vlan", buf, 4, COF_PROTO_UDP, 7, 0x0001,
	    "203.0.113.9", "198.51.100.2", 4500, 5000,
	    NULL, "192.168.1.100", 0, 0, 0, 0, 0, &nl, &p);
	fwd("v4 vlan to vlan", buf, 4, COF_PROTO_TCP, 10, 0,
	    "10.10.0.5", "10.20.0.7", 1234, 80,
	    NULL, NULL, 0, 0, 20, 0, 0, &nl, &p);
	/* IPv6: routed, and NAT66 */
	fwd("v6 tcp routed", buf, 6, COF_PROTO_TCP, 0, 0,
	    "2001:db8:1::100", "2001:db8:ffff::9", 51000, 443,
	    NULL, NULL, 0, 0, 0, 0, 0, &nl, &p);
	fwd("v6 udp nat66", buf, 6, COF_PROTO_UDP, 0, 0,
	    "fd00::100", "2001:db8:ffff::9", 51000, 443,
	    "2001:db8:1::2", NULL, 62000, 0, 0, 0, 0, &nl, &p);
	fwd("v6 to pppoe", buf, 6, COF_PROTO_TCP, 0, 0,
	    "2001:db8:1::100", "2001:db8:ffff::9", 51000, 443,
	    NULL, NULL, 0, 0, 0, 0x22, 0, &nl, &p);

	/* frames that must go to the stack */
	f = mkframe(buf, &len, 4, COF_PROTO_TCP, 0, 0, 0, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0x02, 0);
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_TCP, "punt SYN");
	f = mkframe(buf, &len, 4, COF_PROTO_TCP, 0, 0, 0, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0x11, 0);
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_TCP, "punt FIN");
	f = mkframe(buf, &len, 4, COF_PROTO_TCP, 0, 0, 0, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0x14, 0);
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_TCP, "punt RST");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 1, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_TTL, "punt TTL 1");
	f = mkframe(buf, &len, 6, COF_PROTO_UDP, 0, 0, 10, 1, "::1",
		    "::2", 1, 2, 0, 0);
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_TTL, "punt hop limit 1");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	put_unaligned_be16(0x2000, f + 14 + 6);		/* MF */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_FRAG, "punt fragment");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	f[14] = 0x46;					/* IP options */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_L3, "punt IP options");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	f[14 + 9] = 1;					/* ICMP */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_PROTO, "punt ICMP");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	f[0] = 0x01;					/* multicast */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_L2, "punt multicast");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	CHECK(cof_parse(f, len - 1, &p, &k) == COF_PUNT_L3, "punt truncated");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0x55, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	put_unaligned_be16(0xc021, f + 14 + 6);		/* LCP */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_L2, "punt PPP LCP");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0x55, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	put_unaligned_be16(99, f + 14 + 4);		/* PPPoE length */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_L3, "punt bad PPPoE length");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	put_unaligned_be16(0x0806, f + 12);		/* ARP */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_L2, "punt ARP");
	f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64, "1.1.1.1",
		    "2.2.2.2", 1, 2, 0, 0);
	put_unaligned_be16(0x8100, f + 12);
	put_unaligned_be16(0x0000, f + 14);		/* priority tag */
	CHECK(cof_parse(f, len, &p, &k) == COF_PUNT_L2, "punt priority tag");

	/* both directions of one connection give distinct keys */
	{
		struct cof_key k1, k2;

		f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64,
			    "1.1.1.1", "2.2.2.2", 1, 2, 0, 0);
		cof_parse(f, len, &p, &k1);
		f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64,
			    "2.2.2.2", "1.1.1.1", 2, 1, 0, 0);
		cof_parse(f, len, &p, &k2);
		CHECK(memcmp(&k1, &k2, sizeof(k1)), "directions differ");
		f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 10, 64,
			    "1.1.1.1", "2.2.2.2", 1, 2, 0, 3);
		cof_parse(f, len, &p, &k2);
		CHECK(!memcmp(&k1, &k2, sizeof(k1)),
		      "padding does not change the key");
	}

	/* TTL decrement across the checksum wrap */
	for (i = 2; i < 256; i += 37) {
		struct cof_act a;

		f = mkframe(buf, &len, 4, COF_PROTO_UDP, 0, 0, 3, i,
			    "255.255.255.1", "255.255.254.255", 65535, 65535,
			    0, 0);
		cof_parse(f, len, &p, &k);
		act_init(&a, &k);
		cof_act_diffs(&a, &k);
		cof_rewrite(&a, &p, 4, COF_PROTO_UDP, &nl);
		if (!ip4_csum_ok(p.l3) || p.l3[8] != i - 1)
			break;
	}
	CHECK(i >= 256, "ttl decrement keeps the ip checksum valid");

	printf("%d ok, %d failed\n", oks, fails);
	return fails ? 1 : 0;
}
