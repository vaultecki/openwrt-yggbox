// SPDX-FileCopyrightText: 2026 ecki
// SPDX-License-Identifier: GPL-2.0-or-later
//
// A clock of its own for each test box, as LD_PRELOAD. Nobody may set the real one in a
// namespace. The difference in seconds is in CLOCK, setting the clock changes it.
// Uses no libc, because the boxes have a different one than the computer. x86-64 only.
struct ts { long sec, nsec; };

static long call(long n, long a, long b, long c, long d, long e, long f) {
	register long r10 __asm__("r10") = d, r8 __asm__("r8") = e, r9 __asm__("r9") = f;
	__asm__ volatile("syscall" : "+a"(n) : "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8), "r"(r9) : "rcx", "r11", "memory");
	return n;
}

static volatile long *offset(void) {
	static volatile long *p, none;
	if (!p) {
		long fd = call(2, (long)CLOCK, 2, 0, 0, 0, 0);
		long m = fd < 0 ? -1 : call(9, 0, 8, 3, 1, fd, 0);
		if (fd >= 0)
			call(3, fd, 0, 0, 0, 0, 0);
		p = m < 0 ? &none : (volatile long *)m;
	}
	return p;
}

int clock_gettime(int id, struct ts *t) {
	long r = call(228, id, (long)t, 0, 0, 0, 0);
	if (!r && (id == 0 || id == 5))
		t->sec += *offset();
	return r ? -1 : 0;
}

long time(long *p) {
	struct ts t;
	clock_gettime(0, &t);
	if (p)
		*p = t.sec;
	return t.sec;
}

int gettimeofday(struct ts *v, void *zone) {
	clock_gettime(0, v);
	v->nsec /= 1000;
	return 0;
}

int clock_settime(int id, const struct ts *t) {
	*offset() += t->sec - time(0);
	return 0;
}

int settimeofday(const struct ts *v, const void *zone) {
	return v ? clock_settime(0, v) : 0;
}
