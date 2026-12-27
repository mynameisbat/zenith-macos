"""Run one Swift test filter with a private process group and a bounded deadline."""
import os
import signal
import subprocess
import sys


def run(limit, pattern, options=()):
    if limit < 1:
        raise ValueError("SUITE_TIMEOUT must be positive")
    with subprocess.Popen(["swift", "test", "--skip-build", *options, "--filter", pattern],
                          start_new_session=True) as child:
        try:
            code = child.wait(timeout=limit)
            return code if code >= 0 else 128 - code
        except subprocess.TimeoutExpired:
            # SwiftPM may exit before its testing helper. Keep the group isolated
            # until both have had a chance to finish.
            try:
                os.killpg(child.pid, signal.SIGINT)
                try:
                    child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    pass
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            return 124


if __name__ == "__main__":
    sys.exit(run(int(sys.argv[1]), sys.argv[2], sys.argv[3:]))
