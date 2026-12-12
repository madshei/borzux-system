#!/usr/bin/env python3
"""Exercise the image's real login/PAM on the fixture's own devpts instance."""
import errno
import fcntl
import os
import select
import signal
import stat
import struct
import sys
import termios
import time
from pathlib import Path

# Linux devpts ioctls, identical on x86_64 and aarch64.
TIOCGPTN = 0x80045430
TIOCSPTLCK = 0x40045431


def allocate_pty(root):
    master = os.open(root / 'dev/pts/ptmx', os.O_RDWR | os.O_NOCTTY)
    try:
        fcntl.ioctl(master, TIOCSPTLCK, struct.pack('i', 0))
        number = struct.unpack('I', fcntl.ioctl(master, TIOCGPTN, bytes(4)))[0]
        slave = os.open(root / 'dev/pts' / str(number), os.O_RDWR | os.O_NOCTTY)
        return master, slave
    except BaseException:
        os.close(master)
        raise


# util-linux emits "Password incorrect" with LOGIN_KEEP_USERNAME enabled.
REJECTION_MESSAGES = (b'password incorrect', b'login incorrect', b'authentication failure')


def attempt(root, password, good, retry=False):
    marker = root / 'run/borzux-auth/ready'
    marker.unlink(missing_ok=True)
    master, slave = allocate_pty(root)
    pid = os.fork()
    if pid == 0:
        try:
            os.close(master)
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
            for fd in (0, 1, 2):
                os.dup2(slave, fd)
            if slave > 2:
                os.close(slave)
            os.chroot(root)
            os.chdir('/')
            os.execve('/bin/login', ['login', 'fixtureuser'], {
                'LC_ALL': 'C', 'TERM': 'dumb', 'PATH': '/usr/sbin:/usr/bin:/sbin:/bin',
            })
        except BaseException as exc:
            os.write(2, ('PTY/login launch failed: %s\n' % exc).encode())
            os._exit(127)
    # Keep a slave descriptor until cleanup. login may revoke/reopen its tty;
    # a transient EIO on the master is not evidence that login has exited.
    out = b''
    sent = False
    rejected = False
    retry_sent = False
    status = None
    deadline = time.monotonic() + 40
    try:
        while time.monotonic() < deadline:
            if marker.exists():
                assert good and sent and (not retry or retry_sent), 'PAM opened a session without correct password submission'
                info = marker.stat()
                assert info.st_uid == 0 and stat.S_IMODE(info.st_mode) == 0o600, 'Invalid auth marker ownership/mode'
                return
            readable, _, _ = select.select([master], [], [], 0.2)
            if readable:
                try:
                    data = os.read(master, 4096)
                except OSError as exc:
                    if exc.errno != errno.EIO:
                        raise
                    data = b''
                    time.sleep(0.05)
                out = (out + data)[-8192:]
                lower = out.lower()
                if not sent and b'password:' in lower:
                    assert not (termios.tcgetattr(master)[3] & termios.ECHO), "PAM password prompt has terminal echo enabled"
                    os.write(master, password + b'\n')
                    sent = True
                    out = b''
                elif retry and sent and not retry_sent:
                    if any(message in lower for message in REJECTION_MESSAGES):
                        rejected = True
                    if rejected and b'login:' in lower:
                        raise AssertionError('Login asked for a username after incorrect password')
                    if rejected and b'password:' in lower:
                        assert not marker.exists(), 'Wrong password opened a session before retry'
                        assert not (termios.tcgetattr(master)[3] & termios.ECHO), "PAM retry prompt has terminal echo enabled"
                        os.write(master, b'BorzuxFixtureOnly-92!\n')
                        retry_sent = True
                        out = b''
                elif sent and not good and any(message in lower for message in REJECTION_MESSAGES):
                    assert not marker.exists(), 'Wrong password opened a session'
                    return
            child, code = os.waitpid(pid, os.WNOHANG)
            if child:
                status = code
                # Drain output already buffered before reporting an early exit.
                while select.select([master], [], [], 0)[0]:
                    try:
                        data = os.read(master, 4096)
                    except OSError:
                        break
                    if not data:
                        break
                    out = (out + data)[-8192:]
                if marker.exists() and good and sent and (not retry or retry_sent):
                    info = marker.stat()
                    assert info.st_uid == 0 and stat.S_IMODE(info.st_mode) == 0o600
                    return
                if not good and sent and not marker.exists() and any(x in out.lower() for x in REJECTION_MESSAGES):
                    return
                break
        result = 'timeout' if status is None else str(os.waitstatus_to_exitcode(status))
        # Never echo passwords (even if terminal echo was unexpectedly enabled).
        safe = out.replace(password, b'[redacted]').replace(b'BorzuxFixtureOnly-92!', b'[redacted]')
        raise AssertionError(f'PAM login failed: expected_good={good}, password_prompt_seen={sent}, child={result}, marker={marker.exists()}, tty_output={safe.decode(errors="replace")!r}')
    finally:
        if status is None:
            for kill in (os.killpg, os.kill):
                try:
                    kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            try:
                os.waitpid(pid, 0)
            except ChildProcessError:
                pass
        os.close(master)
        os.close(slave)


def main():
    root = Path(sys.argv[1]).resolve()
    attempt(root, b'not-the-fixture-password', False)
    attempt(root, b'BorzuxFixtureOnly-92!', True)
    attempt(root, b'not-the-fixture-password', True, retry=True)
    print('Real PAM console login: wrong password rejected, correct password opened a root-owned session marker.')


if __name__ == '__main__':
    main()
