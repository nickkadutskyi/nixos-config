/*
 * Runs Ladybird on a terminal of its own and passes everything between that and
 * the real terminal. Ladybird ignores the terminal's reports about light and
 * dark (mode 2031), so this reads them on the way and writes "light" or "dark"
 * to file descriptor 3, or "supported" when the terminal knows the mode.
 *
 * https://github.com/contour-terminal/contour/blob/master/docs/vt-extensions/color-palette-update-notifications.md
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#ifdef __APPLE__
#include <util.h>
#else
#include <pty.h>
#endif

#define REPORTS 3

static int terminal;
static pid_t child;

static void resize(int number) {
  (void)number;
  int error = errno;
  struct winsize size;
  if (ioctl(STDIN_FILENO, TIOCGWINSZ, &size) == 0) ioctl(terminal, TIOCSWINSZ, &size);
  errno = error;
}

/* Ladybird puts the terminal back in order before it stops */
static void stop(int number) {
  int error = errno;
  kill(child, number);
  errno = error;
}

static void send(int file, const char *bytes, size_t length) {
  while (length > 0) {
    ssize_t written = write(file, bytes, length);
    if (written < 0 && errno != EINTR) return;
    if (written < 0) continue;
    bytes += written;
    length -= written;
  }
}

static void report(const char *line) { send(REPORTS, line, strlen(line)); }

/* Finds the reports, also when one arrives in pieces */
static void watch(const char *bytes, size_t length) {
  static char sequence[16];
  static size_t used;
  for (size_t index = 0; index < length; index++) {
    char byte = bytes[index];
    if (byte == '\x1b') used = 0;
    else if (used == 0) continue;
    if (used == sizeof sequence - 1) {
      used = 0;
      continue;
    }
    sequence[used++] = byte;
    sequence[used] = '\0';
    if (used < 3 || byte < '@' || byte > '~') continue;
    if (!strcmp(sequence, "\x1b[?997;1n")) report("dark\n");
    if (!strcmp(sequence, "\x1b[?997;2n")) report("light\n");
    if (!strcmp(sequence, "\x1b[?2031;1$y") || !strcmp(sequence, "\x1b[?2031;2$y")) report("supported\n");
    used = 0;
  }
}

int main(int count, char **arguments) {
  struct termios original;
  struct winsize size;
  if (count < 2 || tcgetattr(STDIN_FILENO, &original) || ioctl(STDIN_FILENO, TIOCGWINSZ, &size)) return 1;

  fcntl(REPORTS, F_SETFD, FD_CLOEXEC);
  child = forkpty(&terminal, NULL, &original, &size);
  if (child < 0) return 1;
  if (child == 0) {
    execvp(arguments[1], arguments + 1);
    _exit(127);
  }

  signal(SIGPIPE, SIG_IGN);
  signal(SIGWINCH, resize);
  signal(SIGTERM, stop);
  signal(SIGINT, stop);
  signal(SIGHUP, stop);
  resize(0);
  struct termios raw = original;
  cfmakeraw(&raw);
  tcsetattr(STDIN_FILENO, TCSANOW, &raw);
  /* Waiting for Ladybird to read must not keep it from writing */
  fcntl(terminal, F_SETFL, fcntl(terminal, F_GETFL) | O_NONBLOCK);

  const char *ask = "\x1b[?2031$p\x1b[?2031h";
  send(STDOUT_FILENO, ask, strlen(ask));

  static char input[4096], output[65536];
  size_t start = 0, end = 0;
  bool open = true;
  for (;;) {
    struct pollfd files[] = {
        {open && start == end ? STDIN_FILENO : -1, POLLIN, 0},
        {terminal, start < end ? POLLIN | POLLOUT : POLLIN, 0},
    };
    if (poll(files, 2, -1) < 0) {
      if (errno == EINTR) continue;
      break;
    }
    if (files[0].revents) {
      ssize_t length = read(STDIN_FILENO, input, sizeof input);
      if (length > 0) {
        watch(input, length);
        start = 0;
        end = length;
      } else if (length == 0 || errno != EINTR) {
        /* The pane is gone */
        open = false;
        kill(child, SIGHUP);
      }
    }
    if (start < end) {
      ssize_t length = write(terminal, input + start, end - start);
      if (length > 0) start += length;
    }
    if (files[1].revents & (POLLIN | POLLHUP | POLLERR)) {
      ssize_t length = read(terminal, output, sizeof output);
      if (length > 0) send(STDOUT_FILENO, output, length);
      else if (length == 0 || (errno != EINTR && errno != EAGAIN)) break;
    }
  }

  const char *leave = "\x1b[?2031l";
  send(STDOUT_FILENO, leave, strlen(leave));
  tcsetattr(STDIN_FILENO, TCSANOW, &original);
  int status = 0;
  while (waitpid(child, &status, 0) < 0 && errno == EINTR) continue;
  return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
