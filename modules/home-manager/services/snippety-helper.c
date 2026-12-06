// The only program that holds Snippety Helper's Downloads folder access.
//
// launchd starts this binary, so macOS attributes every process it spawns
// to it and checks its privacy grants instead of theirs. It runs
// one fixed loop script with a fixed environment and takes no arguments,
// so a launchd job someone else creates can't make it run anything else.
// It spawns the loop instead of exec'ing it so the running image, and
// therefore the identity macOS checks, stays this binary.
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/wait.h>

int main(void) {
  char *argv[] = {"/bin/bash", "--noprofile", "--norc", LOOP, NULL};
  char *envp[] = {"HOME=" HOME, "PATH=/usr/bin:/bin:/usr/sbin:/sbin", NULL};
  pid_t pid;
  int status;
  int err = posix_spawn(&pid, argv[0], NULL, NULL, argv, envp);
  if (err != 0) {
    fprintf(stderr, "snippety-helper: can't start %s: %d\n", LOOP, err);
    return 127;
  }
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) return 1;
  }
  return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
