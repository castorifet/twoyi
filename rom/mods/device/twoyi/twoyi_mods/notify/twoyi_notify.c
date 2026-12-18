/*
 * twoyi_notify: tells the twoyi app about the guest, the way the original
 * (Android 8.1) twoyi ROM did from its modified system_server: one message
 * on the app's abstract SEQPACKET socket "TWOYI_SOCK".
 *
 *   twoyi_notify [BOOT_COMPLETED|SWITCH_HOST|SETTINGS]
 *
 * Abstract sockets are shared with the host app (same network namespace),
 * and bionic does not translate them.
 */
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

int main(int argc, char** argv) {
  const char* msg = argc > 1 ? argv[1] : "BOOT_COMPLETED";
  static const char kName[] = "TWOYI_SOCK";
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  memcpy(addr.sun_path + 1, kName, sizeof(kName) - 1);
  socklen_t len = offsetof(struct sockaddr_un, sun_path) + 1 + sizeof(kName) - 1;

  for (int attempt = 0; attempt < 30; attempt++) {
    int fd = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC, 0);
    if (fd < 0) {
      perror("twoyi_notify: socket");
      return 1;
    }
    if (connect(fd, (struct sockaddr*)&addr, len) == 0) {
      ssize_t n = write(fd, msg, strlen(msg));
      close(fd);
      if (n == (ssize_t)strlen(msg)) return 0;
      perror("twoyi_notify: write");
      return 1;
    }
    int err = errno;
    close(fd);
    if (err != ECONNREFUSED && err != ENOENT) {
      fprintf(stderr, "twoyi_notify: connect: %s\n", strerror(err));
      return 1;
    }
    sleep(1);  /* the app (re)binds its socket on start */
  }
  fprintf(stderr, "twoyi_notify: the twoyi app is not listening\n");
  return 1;
}
