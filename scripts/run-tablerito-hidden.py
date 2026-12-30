"""Launch the installed Tablerito updater without allocating a console."""

import subprocess
import sys
from pathlib import Path


def main(project: Path, powershell: Path, docker: Path, git: Path) -> int:
    state = Path(__file__).resolve().parent
    command = [
        str(powershell), "-NoProfile", "-NonInteractive",
        "-ExecutionPolicy", "RemoteSigned",
        "-File", str(state / "update-tablerito.ps1"),
        "-ProjectDirectory", str(project),
        "-DockerExe", str(docker),
        "-GitExe", str(git),
        "-StateDirectory", str(state),
    ]
    with (state / "launcher.log").open("w", encoding="utf-8") as log:
        try:
            return subprocess.run(
                command,
                cwd=project,
                stdin=subprocess.DEVNULL,
                stdout=log,
                stderr=subprocess.STDOUT,
                creationflags=subprocess.CREATE_NO_WINDOW,
                check=False,
            ).returncode
        except OSError as error:
            print(f"PowerShell could not start: {error}", file=log)
            return 1


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(2)
    sys.exit(main(*(Path(arg) for arg in sys.argv[1:])))
