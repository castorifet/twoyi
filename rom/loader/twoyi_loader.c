/*
 * twoyi_loader - userspace exec for the twoyi container (arm64).
 *
 * Guest programs cannot be exec'd directly by the host kernel: their
 * PT_INTERP (/system/bin/linker64) would be resolved on the *host*. The
 * patched guest bionic therefore runs every program as
 *
 *     $TYLOADER -T <host path of program> <guest path of program> argv0 argv1 ...
 *
 * This loader maps the program and its interpreter (looked up inside the
 * rootfs), rebuilds the initial stack with the guest argv, the unchanged
 * environment and a fixed-up auxiliary vector, then jumps to the
 * interpreter. "#!" scripts are handled the same way the kernel does.
 *
 * It is freestanding (no libc, raw syscalls) and position independent
 * without relocations, so it runs as a static-pie executable. It ships in
 * the app as lib/arm64-v8a/libtwoyi_loader.so so that Android extracts it
 * into the (executable) native library directory.
 *
 * The rootfs defaults to /data/data/io.twoyi/rootfs; $TWOYI_ROOTFS
 * overrides it (used by the tests).
 */

#include <stddef.h>
#include <stdint.h>

#if !defined(__aarch64__)
#error "twoyi_loader supports arm64 only"
#endif

/* ---- syscalls ---------------------------------------------------------- */

#define NR_openat 56
#define NR_close 57
#define NR_read 63
#define NR_write 64
#define NR_pread64 67
#define NR_exit_group 94
#define NR_munmap 215
#define NR_mmap 222
#define NR_mprotect 226

static long sys6(long n, long a, long b, long c, long d, long e, long f) {
  register long x8 __asm__("x8") = n;
  register long x0 __asm__("x0") = a;
  register long x1 __asm__("x1") = b;
  register long x2 __asm__("x2") = c;
  register long x3 __asm__("x3") = d;
  register long x4 __asm__("x4") = e;
  register long x5 __asm__("x5") = f;
  __asm__ volatile("svc #0"
                   : "+r"(x0)
                   : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5)
                   : "memory", "cc");
  return x0;
}

#define AT_FDCWD (-100)
#define O_RDONLY 0
#define O_CLOEXEC 02000000
#define PROT_NONE 0
#define PROT_READ 1
#define PROT_WRITE 2
#define PROT_EXEC 4
#define MAP_PRIVATE 0x02
#define MAP_FIXED 0x10
#define MAP_ANONYMOUS 0x20

static int sys_open(const char* p) { return (int)sys6(NR_openat, AT_FDCWD, (long)p, O_RDONLY | O_CLOEXEC, 0, 0, 0); }
static void sys_close(int fd) { sys6(NR_close, fd, 0, 0, 0, 0, 0); }
static long sys_pread(int fd, void* b, size_t n, long off) { return sys6(NR_pread64, fd, (long)b, (long)n, off, 0, 0); }
static long sys_write(int fd, const void* b, size_t n) { return sys6(NR_write, fd, (long)b, (long)n, 0, 0, 0); }
static void* sys_mmap(void* a, size_t n, int prot, int flags, int fd, long off) {
  return (void*)sys6(NR_mmap, (long)a, (long)n, prot, flags, fd, off);
}
static long sys_mprotect(void* a, size_t n, int prot) { return sys6(NR_mprotect, (long)a, (long)n, prot, 0, 0, 0); }
static __attribute__((noreturn)) void sys_exit(int code) {
  for (;;) sys6(NR_exit_group, code, 0, 0, 0, 0, 0);
}
static int is_err(long v) { return (unsigned long)v > (unsigned long)-4096; }

/* ---- freestanding helpers ---------------------------------------------- */

void* memcpy(void* d, const void* s, size_t n) {
  unsigned char* dp = d;
  const unsigned char* sp = s;
  while (n--) *dp++ = *sp++;
  return d;
}

void* memset(void* d, int c, size_t n) {
  unsigned char* dp = d;
  while (n--) *dp++ = (unsigned char)c;
  return d;
}

static size_t str_len(const char* s) {
  size_t n = 0;
  while (s[n]) n++;
  return n;
}

static int str_eq(const char* a, const char* b) {
  while (*a && *a == *b) a++, b++;
  return *a == *b;
}

static int str_prefix(const char* s, const char* p) {
  while (*p) {
    if (*s++ != *p++) return 0;
  }
  return 1;
}

static void say(const char* s) { sys_write(2, s, str_len(s)); }

static __attribute__((noreturn)) void die(const char* what, const char* detail, long err) {
  say("twoyi_loader: ");
  say(what);
  if (detail) {
    say(": ");
    say(detail);
  }
  if (err) {
    char num[24];
    int i = sizeof(num);
    unsigned long v = (unsigned long)(-err);
    num[--i] = 0;
    do {
      num[--i] = '0' + v % 10;
      v /= 10;
    } while (v && i > 0);
    say(" (errno ");
    say(num + i);
    say(")");
  }
  say("\n");
  sys_exit(127);
}

/* Bump allocator over anonymous memory; nothing is ever freed. */
static char* g_heap;
static size_t g_heap_left;

static void* alloc(size_t n) {
  n = (n + 15) & ~(size_t)15;
  if (n > g_heap_left) {
    size_t chunk = n > (1 << 16) ? n : (1 << 16);
    void* p = sys_mmap(0, chunk, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (is_err((long)p)) die("out of memory", 0, (long)p);
    g_heap = p;
    g_heap_left = chunk;
  }
  void* r = g_heap;
  g_heap += n;
  g_heap_left -= n;
  return r;
}

static char* concat(const char* a, const char* b) {
  size_t la = str_len(a), lb = str_len(b);
  char* r = alloc(la + lb + 1);
  memcpy(r, a, la);
  memcpy(r + la, b, lb + 1);
  return r;
}

/* ---- ELF ---------------------------------------------------------------- */

typedef struct {
  unsigned char e_ident[16];
  uint16_t e_type, e_machine;
  uint32_t e_version;
  uint64_t e_entry, e_phoff, e_shoff;
  uint32_t e_flags;
  uint16_t e_ehsize, e_phentsize, e_phnum, e_shentsize, e_shnum, e_shstrndx;
} Ehdr;

typedef struct {
  uint32_t p_type, p_flags;
  uint64_t p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_align;
} Phdr;

#define ET_EXEC 2
#define ET_DYN 3
#define EM_AARCH64 183
#define PT_LOAD 1
#define PT_INTERP 3
#define PT_PHDR 6
#define PF_X 1
#define PF_W 2
#define PF_R 4

#define AT_NULL 0
#define AT_PHDR 3
#define AT_PHENT 4
#define AT_PHNUM 5
#define AT_PAGESZ 6
#define AT_BASE 7
#define AT_FLAGS 8
#define AT_ENTRY 9
#define AT_EXECFN 31

#define MAX_PHDRS 32

typedef struct {
  uintptr_t base; /* lowest mapped address */
  uintptr_t bias;
  uintptr_t phdr;
  uintptr_t entry;
  int phnum;
  char* interp; /* guest path, or 0 */
} Image;

static size_t g_page = 4096;

static uintptr_t page_down(uintptr_t v) { return v & ~(g_page - 1); }
static uintptr_t page_up(uintptr_t v) { return (v + g_page - 1) & ~(g_page - 1); }

static int prot_of(uint32_t f) {
  return ((f & PF_R) ? PROT_READ : 0) | ((f & PF_W) ? PROT_WRITE : 0) | ((f & PF_X) ? PROT_EXEC : 0);
}

static void load_elf(int fd, const char* path, Image* img) {
  Ehdr eh;
  Phdr ph[MAX_PHDRS];
  long r = sys_pread(fd, &eh, sizeof(eh), 0);
  if (r != (long)sizeof(eh) || eh.e_ident[0] != 0x7f || eh.e_ident[1] != 'E' ||
      eh.e_ident[2] != 'L' || eh.e_ident[3] != 'F') {
    die("not an ELF file", path, r < 0 ? r : 0);
  }
  if (eh.e_ident[4] != 2 /* ELFCLASS64 */ || eh.e_machine != EM_AARCH64) die("not an arm64 ELF", path, 0);
  if (eh.e_type != ET_EXEC && eh.e_type != ET_DYN) die("not an executable", path, 0);
  if (eh.e_phentsize != sizeof(Phdr) || eh.e_phnum == 0 || eh.e_phnum > MAX_PHDRS) die("bad program headers", path, 0);
  r = sys_pread(fd, ph, eh.e_phnum * sizeof(Phdr), eh.e_phoff);
  if (r != (long)(eh.e_phnum * sizeof(Phdr))) die("cannot read program headers", path, r < 0 ? r : 0);

  uintptr_t lo = (uintptr_t)-1, hi = 0;
  img->interp = 0;
  for (int i = 0; i < eh.e_phnum; i++) {
    if (ph[i].p_type == PT_LOAD) {
      if (ph[i].p_vaddr < lo) lo = ph[i].p_vaddr;
      if (ph[i].p_vaddr + ph[i].p_memsz > hi) hi = ph[i].p_vaddr + ph[i].p_memsz;
    } else if (ph[i].p_type == PT_INTERP) {
      if (ph[i].p_filesz == 0 || ph[i].p_filesz > 4096) die("bad PT_INTERP", path, 0);
      img->interp = alloc(ph[i].p_filesz + 1);
      r = sys_pread(fd, img->interp, ph[i].p_filesz, ph[i].p_offset);
      if (r != (long)ph[i].p_filesz) die("cannot read PT_INTERP", path, r < 0 ? r : 0);
      img->interp[ph[i].p_filesz] = 0;
    }
  }
  if (hi <= lo) die("no loadable segments", path, 0);
  lo = page_down(lo);
  hi = page_up(hi);

  /* Reserve the whole span first so segments land at fixed offsets. */
  void* want = eh.e_type == ET_EXEC ? (void*)lo : 0;
  int flags = MAP_PRIVATE | MAP_ANONYMOUS | (eh.e_type == ET_EXEC ? MAP_FIXED : 0);
  void* base = sys_mmap(want, hi - lo, PROT_NONE, flags, -1, 0);
  if (is_err((long)base)) die("cannot reserve address space", path, (long)base);
  uintptr_t bias = (uintptr_t)base - lo;

  uintptr_t mapped_end = 0; /* end of the pages mapped so far */
  for (int i = 0; i < eh.e_phnum; i++) {
    Phdr* p = &ph[i];
    if (p->p_type != PT_LOAD) continue;
    int prot = prot_of(p->p_flags);
    uintptr_t seg = bias + p->p_vaddr;
    uintptr_t seg_page = page_down(seg);
    uintptr_t file_end = seg + p->p_filesz;
    uintptr_t mem_end = seg + p->p_memsz;
    int has_bss = p->p_memsz > p->p_filesz;
    /* bss starting inside a page that holds file data (this segment's, or
     * the previous segment's for a file-less segment) is zeroed in place. */
    int zero_in_page = has_bss && (file_end & (g_page - 1)) != 0 &&
                       (p->p_filesz > 0 || seg_page < mapped_end);

    if (p->p_filesz > 0) {
      void* m = sys_mmap((void*)seg_page, file_end - seg_page,
                         prot | (zero_in_page ? PROT_WRITE : 0),
                         MAP_PRIVATE | MAP_FIXED, fd, (long)page_down(p->p_offset));
      if (is_err((long)m)) die("cannot map segment", path, (long)m);
      if (page_up(file_end) > mapped_end) mapped_end = page_up(file_end);
    }
    if (has_bss) {
      uintptr_t anon;
      if (zero_in_page) {
        uintptr_t zp = page_down(file_end);
        if (p->p_filesz == 0) sys_mprotect((void*)zp, g_page, prot | PROT_WRITE);
        memset((void*)file_end, 0, page_up(file_end) - file_end);
        if (!(prot & PROT_WRITE)) sys_mprotect((void*)zp, g_page, prot);
        anon = page_up(file_end);
      } else if (p->p_filesz == 0) {
        anon = seg_page; /* file-less segment on fresh pages */
      } else {
        anon = page_up(file_end);
      }
      if (mem_end > anon) {
        void* m = sys_mmap((void*)anon, page_up(mem_end) - anon, prot,
                           MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0);
        if (is_err((long)m)) die("cannot map bss", path, (long)m);
      }
      if (page_up(mem_end) > mapped_end) mapped_end = page_up(mem_end);
    }
  }

  img->base = (uintptr_t)base;
  img->bias = bias;
  img->entry = bias + eh.e_entry;
  img->phnum = eh.e_phnum;
  img->phdr = 0;
  for (int i = 0; i < eh.e_phnum; i++) {
    if (ph[i].p_type == PT_PHDR) img->phdr = bias + ph[i].p_vaddr;
  }
  if (!img->phdr) {
    for (int i = 0; i < eh.e_phnum; i++) {
      if (ph[i].p_type == PT_LOAD && eh.e_phoff >= ph[i].p_offset &&
          eh.e_phoff < ph[i].p_offset + ph[i].p_filesz) {
        img->phdr = bias + ph[i].p_vaddr + (eh.e_phoff - ph[i].p_offset);
      }
    }
  }
  if (!img->phdr) die("program headers are not mapped", path, 0);
}

/* ---- main --------------------------------------------------------------- */

static const char kDefaultRoot[] = "/data/data/io.twoyi/rootfs";
static const char kRootEnv[] = "TWOYI_ROOTFS=";

/* Space between the original stack pointer and our own frames; the new
 * initial stack is built there (see _start). */
#define STACK_GAP (64 * 1024)

__attribute__((noreturn)) void loader_main(uintptr_t* sp);

__asm__(
    ".text\n"
    ".global _start\n"
    ".type _start,%function\n"
    "_start:\n"
    "  mov x0, sp\n"
    "  sub sp, sp, #" "0x10000" "\n"
    "  mov x29, #0\n"
    "  mov x30, #0\n"
    "  bl loader_main\n"
    "  brk #0\n"
    ".global twoyi_jump\n"
    ".type twoyi_jump,%function\n"
    "twoyi_jump:\n"     /* x0 = new sp, x1 = entry */
    "  mov sp, x0\n"
    "  mov x0, #0\n"    /* no rtld fini */
    "  mov x29, #0\n"
    "  mov x30, #0\n"
    "  br x1\n");

__attribute__((noreturn)) void twoyi_jump(uintptr_t sp, uintptr_t entry);

void loader_main(uintptr_t* sp) {
  long argc = (long)sp[0];
  char** argv = (char**)(sp + 1);
  char** envp = argv + argc + 1;
  long envc = 0;
  while (envp[envc]) envc++;
  uintptr_t* auxv = (uintptr_t*)(envp + envc + 1);
  long auxc = 0;
  while (auxv[auxc * 2] != AT_NULL) auxc++;

  for (long i = 0; i < auxc; i++) {
    if (auxv[i * 2] == AT_PAGESZ && auxv[i * 2 + 1]) g_page = auxv[i * 2 + 1];
  }

  if (argc < 4 || !str_eq(argv[1], "-T")) {
    say("usage: twoyi_loader -T <host path> <guest path> argv0 [args...]\n");
    sys_exit(127);
  }

  const char* root = kDefaultRoot;
  for (long i = 0; i < envc; i++) {
    if (str_prefix(envp[i], kRootEnv)) root = envp[i] + sizeof(kRootEnv) - 1;
  }

  const char* host = argv[2];
  const char* guest = argv[3];
  long nargc = argc - 4;
  char** nargv = argv + 4;

  /* Resolve "#!" interpreters (like the kernel, up to 4 levels). */
  int fd = -1;
  for (int depth = 0;; depth++) {
    fd = sys_open(host);
    if (fd < 0) die("cannot open", host, fd);
    char head[256];
    long n = sys_pread(fd, head, sizeof(head) - 1, 0);
    if (n < 2 || head[0] != '#' || head[1] != '!') break;
    if (depth == 4) die("too many levels of #!", host, 0);
    sys_close(fd);
    head[n] = 0;
    char* p = head + 2;
    while (*p == ' ' || *p == '\t') p++;
    char* interp = p;
    while (*p && *p != ' ' && *p != '\t' && *p != '\n') p++;
    char* arg = 0;
    if (*p == ' ' || *p == '\t') {
      *p++ = 0;
      while (*p == ' ' || *p == '\t') p++;
      if (*p && *p != '\n') {
        arg = p;
        while (*p && *p != '\n') p++;
        while (p > arg && (p[-1] == ' ' || p[-1] == '\t')) p--;
      }
    }
    *p = 0;
    if (!*interp) die("empty #! line", host, 0);

    /* argv becomes: interp [arg] <script> argv[1..] */
    char** v = alloc(sizeof(char*) * (nargc + 3));
    long k = 0;
    v[k++] = concat(interp, "");
    if (arg) v[k++] = concat(arg, "");
    v[k++] = (char*)guest;
    for (long i = 1; i < nargc; i++) v[k++] = nargv[i];
    v[k] = 0;
    nargv = v;
    nargc = k;
    guest = v[0];
    host = guest[0] == '/' ? concat(root, guest) : guest;
  }

  Image exe, interp;
  load_elf(fd, host, &exe);
  sys_close(fd);

  uintptr_t entry = exe.entry;
  uintptr_t interp_base = 0;
  if (exe.interp) {
    const char* ihost = exe.interp[0] == '/' ? concat(root, exe.interp) : exe.interp;
    int ifd = sys_open(ihost);
    if (ifd < 0) die("cannot open interpreter", ihost, ifd);
    load_elf(ifd, ihost, &interp);
    sys_close(ifd);
    entry = interp.entry;
    interp_base = interp.base;
  }

  /* Build the new initial stack in the gap above our frames. */
  long words = 1 + (nargc + 1) + (envc + 1) + (auxc + 1) * 2;
  if ((unsigned long)words * sizeof(uintptr_t) + 64 > STACK_GAP) die("argument list too long", 0, 0);
  uintptr_t top = (uintptr_t)sp;
  uintptr_t* nsp = (uintptr_t*)((top - words * sizeof(uintptr_t)) & ~(uintptr_t)15);
  uintptr_t* w = nsp;
  *w++ = nargc;
  for (long i = 0; i < nargc; i++) *w++ = (uintptr_t)nargv[i];
  *w++ = 0;
  for (long i = 0; i < envc; i++) *w++ = (uintptr_t)envp[i];
  *w++ = 0;
  for (long i = 0; i < auxc; i++) {
    uintptr_t type = auxv[i * 2], val = auxv[i * 2 + 1];
    switch (type) {
      case AT_PHDR: val = exe.phdr; break;
      case AT_PHENT: val = sizeof(Phdr); break;
      case AT_PHNUM: val = exe.phnum; break;
      case AT_ENTRY: val = exe.entry; break;
      case AT_BASE: val = interp_base; break;
      case AT_FLAGS: val = 0; break;
      case AT_EXECFN: val = (uintptr_t)guest; break;
      default: break;
    }
    *w++ = type;
    *w++ = val;
  }
  *w++ = AT_NULL;
  *w++ = 0;

  twoyi_jump((uintptr_t)nsp, entry);
}
