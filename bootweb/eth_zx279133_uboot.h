/* SPDX-License-Identifier: GPL-2.0 */
#ifndef BOOTWEB_ETH_ZX279133_UBOOT_H
#define BOOTWEB_ETH_ZX279133_UBOOT_H

/*
 * ZX279133 (G7615AV5) Ethernet backend reusing U-Boot 2021.01's resident
 * eth0 driver in DRAM (inspired by traceless/zte133-flash).
 *
 * Locates U-Boot's relocated `struct eth_device` ("eth0") in 0x9e000000..0xa0000000,
 * locates the RX callback hook slot inside `eth0->recv`, and invokes
 * `eth0->init`, `eth0->send`, and `eth0->recv` through `bw_ub_call` with
 * U-Boot's `x18` (gd_t) restored.
 */

#define ZX133_SCAN_START	0x9e000000UL
#define ZX133_SCAN_END		0xa0000000UL
#define ZX133_GD_RELOCADDR	0x70U
#define ZX133_GD_RELOC_OFF	0x98U
#define ZX133_MAX_FRAME		1536U

struct bw_ub_eth_dev {
	char     name[16];					/* 0x00 */
	uint32_t reserved_10;					/* 0x10 */
	uint8_t  mac[6];					/* 0x14 */
	uint8_t  reserved_1a[0x28 - 0x1a];			/* 0x1a */
	int32_t  state;						/* 0x28 */
	int32_t  reserved_2c;					/* 0x2c */
	int      (*init)(void *dev, void *bd);			/* 0x30 */
	int      (*send)(void *dev, void *packet, int length);	/* 0x38 */
	int      (*recv)(void *dev);				/* 0x40 */
	void     (*halt)(void *dev);				/* 0x48 */
};

static uintptr_t g_ub_gd;
static uintptr_t g_ub_reloc_base;
static struct bw_ub_eth_dev *g_ub_eth;
static uintptr_t *g_ub_rx_hook_slot;
static uint8_t g_rx_bounce[2048] __attribute__((aligned(64)));
static uint8_t g_tx_aligned[2048] __attribute__((aligned(64)));
static uint32_t g_rx_pkt_cnt;

static int ub_ptr_in_uboot(uintptr_t p)
{
	return (g_ub_reloc_base != 0UL) &&
	       (p >= g_ub_reloc_base) &&
	       (p < g_ub_reloc_base + 0x400000UL);
}

static uintptr_t ub_scan_rx_hook_slot(uintptr_t recv_fn)
{
	const uint32_t *p = (const uint32_t *)recv_fn;
	int i, j, k;

	for (i = 0; i + 20 < (int)(0x8000U / 4U); i++) {
		uint32_t ins = p[i];
		unsigned rn, rt;
		int blr = 0;

		if ((ins & 0xffc00000U) != 0xf9400000U)
			continue; /* ldr Xt, [Xn, #imm12] */
		rn = (ins >> 5) & 0x1fU;
		rt = ins & 0x1fU;
		if ((p[i + 1] & 0xff000000U) != 0xb5000000U)
			continue; /* cbnz Xt */
		if ((p[i + 1] & 0x1fU) != rt)
			continue;
		for (k = 2; k <= 16; k++) {
			if ((p[i + k] & 0xfffffc1fU) == 0xd63f0000U &&
			    ((p[i + k] >> 5) & 0x1fU) == rt) {
				blr = 1;
				break;
			}
		}
		if (!blr)
			continue;
		for (j = 1; j <= 8 && i - j >= 0; j++) {
			uint32_t a = p[i - j];
			int64_t imm, off;
			uintptr_t apc, page;

			if ((a & 0x9f000000U) != 0x90000000U)
				continue; /* adrp Xd, page */
			if ((a & 0x1fU) != rn)
				continue;
			imm = ((int64_t)((a >> 5) & 0x7ffffU) << 2) | ((a >> 29) & 3U);
			if (imm & (1LL << 20))
				imm -= (1LL << 21);
			off = imm << 12;
			apc = recv_fn + (uintptr_t)(i - j) * 4UL;
			page = (apc & ~0xfffUL) + (uintptr_t)off;
			return page + (uintptr_t)(((ins >> 10) & 0xfffU) * 8UL);
		}
	}
	return 0UL;
}

void bw_rx_hook_c(void *address, int length)
{
	if (length < 14 || (uint32_t)length > ZX133_MAX_FRAME)
		return;
	bw_memcpy(g_rx_bounce, address, (size_t)length);
	g_rx_pkt_cnt++;
	if (g_rx_pkt_cnt == 1U)
		bprintf("[BootWeb] First RX frame received (%d bytes)\n", length);
	process_eth_frame(0, g_rx_bounce, (uint32_t)length);
}

static void zx_eth_hw_init(const uint8_t mac[6])
{
	uintptr_t p;
	uint64_t reloc_off, reloc_addr;
	int rc;

	g_ub_gd = (uintptr_t)read_saved_uboot_x18();
	g_ub_eth = NULL;
	g_ub_rx_hook_slot = NULL;
	g_rx_pkt_cnt = 0U;

	if (g_ub_gd < ZX133_SCAN_START || g_ub_gd >= ZX133_SCAN_END) {
		bprintf("[BootWeb] ERROR: invalid U-Boot gd=0x%lx\n", (unsigned long)g_ub_gd);
		return;
	}

	reloc_addr = *(volatile uint64_t *)(g_ub_gd + ZX133_GD_RELOCADDR);
	reloc_off = *(volatile uint64_t *)(g_ub_gd + ZX133_GD_RELOC_OFF);
	if (reloc_addr < ZX133_SCAN_START || reloc_addr >= ZX133_SCAN_END || reloc_off == 0ULL) {
		bprintf("[BootWeb] ERROR: invalid U-Boot relocaddr=0x%lx off=0x%lx\n",
			(unsigned long)reloc_addr, (unsigned long)reloc_off);
		return;
	}
	g_ub_reloc_base = (uintptr_t)reloc_addr;

	for (p = ZX133_SCAN_START; p + 0x60UL < ZX133_SCAN_END; p += 8UL) {
		struct bw_ub_eth_dev *d = (struct bw_ub_eth_dev *)p;
		if (d->name[0] != 'e' || d->name[1] != 't' || d->name[2] != 'h' ||
		    d->name[3] != '0' || d->name[4] != '\0')
			continue;
		if (!ub_ptr_in_uboot((uintptr_t)d->init) ||
		    !ub_ptr_in_uboot((uintptr_t)d->send) ||
		    !ub_ptr_in_uboot((uintptr_t)d->recv) ||
		    !ub_ptr_in_uboot((uintptr_t)d->halt))
			continue;
		g_ub_eth = d;
		break;
	}

	if (!g_ub_eth) {
		bprintf("[BootWeb] ERROR: U-Boot eth0 device not found (gd=0x%lx reloc=0x%lx)\n",
			(unsigned long)g_ub_gd, (unsigned long)g_ub_reloc_base);
		return;
	}

	g_ub_rx_hook_slot = (uintptr_t *)ub_scan_rx_hook_slot((uintptr_t)g_ub_eth->recv);
	bprintf("[BootWeb] U-Boot eth0 @ 0x%lx (state=%d, reloc=0x%lx, recv=0x%lx, hook=0x%lx)\n",
		(unsigned long)(uintptr_t)g_ub_eth, (int)g_ub_eth->state,
		(unsigned long)g_ub_reloc_base,
		(unsigned long)(uintptr_t)g_ub_eth->recv,
		(unsigned long)(uintptr_t)g_ub_rx_hook_slot);

	if (!g_ub_rx_hook_slot) {
		bprintf("[BootWeb] ERROR: RX hook slot not found in eth0->recv\n");
		g_ub_eth = NULL;
		return;
	}

	/* Sync MAC with U-Boot eth0 if valid, else write ours */
	if ((g_ub_eth->mac[0] | g_ub_eth->mac[1] | g_ub_eth->mac[2] |
	     g_ub_eth->mac[3] | g_ub_eth->mac[4] | g_ub_eth->mac[5]) != 0U) {
		bw_memcpy(g_mac, g_ub_eth->mac, 6);
	} else {
		bw_memcpy(g_ub_eth->mac, mac, 6);
	}

	if (g_ub_eth->state != 2) {
		void *bd = *(void **)g_ub_gd;
		rc = bw_ub_call((uintptr_t)g_ub_eth->init, (uintptr_t)g_ub_eth,
				(uintptr_t)bd, 0, 0, 0, 0, &g_ub_gd);
		bprintf("[BootWeb] U-Boot eth0->init rc=%d\n", rc);
		if (rc < 0) {
			g_ub_eth = NULL;
			return;
		}
		g_ub_eth->state = 2;
	}
}

static void eth_tx_send(int port, const uint8_t *frame, uint32_t len)
{
	uint32_t pad_len = (len < 60U) ? 60U : len;

	(void)port;
	if (!g_ub_eth || len < 14U || len > ZX133_MAX_FRAME)
		return;
	bw_memcpy(g_tx_aligned, frame, len);
	if (pad_len > len)
		bw_memset(g_tx_aligned + len, 0, pad_len - len);
	(void)bw_ub_call((uintptr_t)g_ub_eth->send, (uintptr_t)g_ub_eth,
			 (uintptr_t)g_tx_aligned, (uintptr_t)pad_len,
			 0, 0, 0, &g_ub_gd);
}

static void eth_poll_rx(void)
{
	uintptr_t saved;

	if (!g_ub_eth || !g_ub_rx_hook_slot)
		return;
	saved = *g_ub_rx_hook_slot;
	if (saved != 0UL)
		return;
	*g_ub_rx_hook_slot = (uintptr_t)bw_rx_hook_entry;
	(void)bw_ub_call((uintptr_t)g_ub_eth->recv, (uintptr_t)g_ub_eth,
			 0, 0, 0, 0, 0, &g_ub_gd);
	*g_ub_rx_hook_slot = saved;
}

static void tx_reclaim(void)
{
}

static void phy_poll_once(void)
{
}

#endif /* BOOTWEB_ETH_ZX279133_UBOOT_H */
