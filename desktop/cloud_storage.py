"""Fixed disk report and verified cleanup for Zhijia's private render directory."""
import csv
import fcntl
import hashlib
import json
import os
import re
import signal
import stat
import subprocess
import sys
from pathlib import Path


def locate():
    for proc in Path("/proc").glob("[0-9]*"):
        try:
            args = (proc / "cmdline").read_bytes().decode().split("\0")
            script = next((a for a in args[:5] if Path(a).name == "main.py"), None)
            if not script:
                continue
            cwd = (proc / "cwd").resolve(strict=True)
            base = (cwd / script).resolve().parent
            if not (base / "folder_paths.py").is_file():
                continue
            def path(flag, default):
                return cwd / args[args.index(flag)+1] if flag in args else default
            root = path("--base-directory", base)
            return root, path("--output-directory", root / "output")
        except (OSError, UnicodeError, IndexError):
            continue
    return None, None


def usage(path):
    s = os.statvfs(path)
    return dict(total=s.f_blocks*s.f_frsize, free=s.f_bavail*s.f_frsize,
                used=(s.f_blocks-s.f_bfree)*s.f_frsize)


def parse_gpu(text):
    row = next(csv.reader(text.splitlines(), skipinitialspace=True))
    if len(row) != 6:
        return None
    def number(value, maximum):
        return int(value) if value.strip().isdigit() and int(value) <= maximum else None
    total, used = number(row[2], 10**7), number(row[3], 10**7)
    memory = None
    if total and used is not None and used <= total:
        memory = dict(total=total*1048576, used=used*1048576, free=(total-used)*1048576)
    return dict(name=row[0].strip(), load=number(row[1], 100), memory=memory,
                temperature=number(row[4], 150), power=number(row[5].split(".")[0], 5000))


def h3_busy(directory=Path("/root/.zhijia-h3-431")):
    # Probe advisory locks, not .part files. Interrupted updates do not pin a
    # paid machine indefinitely. Do not create a lock during a read-only poll.
    for name in ("range.lock", "verify.lock"):
        try:
            with (directory / name).open("rb") as stream:
                fcntl.flock(stream, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except FileNotFoundError:
            continue
        except BlockingIOError:
            return True
    return False


def metrics():
    result = {"disk": usage("/"), "gpu": None, "h3Busy": h3_busy()}
    try:
        run = subprocess.run(["nvidia-smi", "--id=0",
            "--query-gpu=name,utilization.gpu,memory.total,memory.used,temperature.gpu,power.draw",
            "--format=csv,noheader,nounits"], capture_output=True, text=True, timeout=4, check=True)
        result["gpu"] = parse_gpu(run.stdout)
    except (OSError, subprocess.SubprocessError, ValueError, csv.Error, StopIteration):
        pass
    return result


def size(path):
    if not path or not path.is_dir() or path.is_symlink() or os.path.ismount(path):
        return None
    try:
        result = subprocess.run(["du", "-skx", str(path)], capture_output=True, timeout=6, check=True)
        return int(result.stdout.split()[0])*1024
    except (ValueError, OSError, subprocess.SubprocessError):
        return None


def report(base, output):
    target = output if output and output.is_dir() else None
    result = dict(system=usage("/"), output=usage(target) if target else None,
                  voice=size(Path("/root/zhijia-tts")),
                  models=size(base / "models" if base else None),
                  temporary=size(base / "temp" if base else None),
                  renders=size(target / "Zhijia" if target else None))
    return result


def archive_folders(name):
    if re.fullmatch(r"clip_[0-9a-f]{32}_[0-9]{5,}_?\.mp4", name):
        return ("Zhijia", "Verified")
    if re.fullmatch(r"(?:Shot_[0-9]+_[0-9]{5,}_?\.mp4|Still_[0-9]+_[0-9]{5,}_?\.png)", name):
        return ("Zhijia",)
    return ()


def inventory(output):
    if not output:
        raise ValueError("no output directory")
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    result = []
    for folders in (("Zhijia",), ("Zhijia", "Verified")):
        fd = os.open(output, flags)
        try:
            for folder in folders:
                child = os.open(folder, flags, dir_fd=fd)
                os.close(fd)
                fd = child
            for name in os.listdir(fd):
                if archive_folders(name) != folders:
                    continue
                st = os.stat(name, dir_fd=fd, follow_symlinks=False)
                if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1 or not st.st_size:
                    continue
                with os.fdopen(os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd), "rb") as f:
                    if not os.path.samestat(st, os.fstat(f.fileno())):
                        continue
                    h = hashlib.sha256()
                    for block in iter(lambda: f.read(1048576), b""):
                        h.update(block)
                    result.append(dict(name=name, digest=h.hexdigest(), size=st.st_size))
        except FileNotFoundError:
            pass
        finally:
            os.close(fd)
    return result


def cleanup(output, name, digest, *, archive=False):
    folders = archive_folders(name)
    if not output or not folders or (not archive and len(folders) != 2):
        return False
    if not re.fullmatch(r"[a-f0-9]{64}", digest):
        return False
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open(output, flags)
    try:
        for folder in folders:
            child = os.open(folder, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        with os.fdopen(os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=fd), "rb") as f:
            before = os.fstat(f.fileno())
            if not stat.S_ISREG(before.st_mode) or before.st_nlink != 1 or not before.st_size:
                return False
            h = hashlib.sha256()
            for block in iter(lambda: f.read(1024*1024), b""):
                h.update(block)
            now = os.stat(name, dir_fd=fd, follow_symlinks=False)
            if h.hexdigest() != digest or (before.st_ino, before.st_dev, before.st_mtime_ns, before.st_size) != (now.st_ino, now.st_dev, now.st_mtime_ns, now.st_size):
                return False
            os.unlink(name, dir_fd=fd)
            return True
    finally:
        os.close(fd)


def locate_video(output, token):
    if not output or not re.fullmatch(r"[a-f0-9]{32}", token):
        return {}
    folder = output / "Zhijia" / "Verified"
    if folder.parent.is_symlink() or folder.is_symlink() or not folder.is_dir():
        return {}
    matches = [p for p in folder.glob(f"clip_{token}_*.mp4")
               if re.fullmatch(rf"clip_{token}_[0-9]{{5,}}_?\.mp4", p.name)]
    if len(matches) != 1:
        return {}
    path = matches[0]
    st = path.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1 or st.st_size <= 12:
        return {}
    return dict(filename=path.name, type="output", subfolder="Zhijia/Verified")


def recover_still(output, seed):
    if not output or not re.fullmatch(r"[0-9]{1,10}", seed):
        return b""
    folder = output / "Zhijia"
    if folder.is_symlink() or not folder.is_dir():
        return b""
    files = [p for p in folder.glob(f"Still_{seed}_*.png")
             if re.fullmatch(rf"Still_{seed}_[0-9]+_?\.png", p.name)]
    if len(files) != 1:
        return b""
    with os.fdopen(os.open(files[0], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        st = os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1 or not 0 < st.st_size <= 32*1024*1024:
            return b""
        return f.read(st.st_size)


if __name__ == "__main__":
    signal.alarm(30)
    if sys.argv[1:] == ["metrics"]:
        print(json.dumps(metrics()))
        sys.exit(0)
    root, dest = locate()
    if sys.argv[1:] == ["archive-list"]:
        print(json.dumps(inventory(dest)))
    elif len(sys.argv) == 4 and sys.argv[1] == "archive-remove":
        print(json.dumps({"removed": cleanup(dest, sys.argv[2], sys.argv[3], archive=True)}))
    elif len(sys.argv) == 1:
        print(json.dumps(report(root, dest)))
    elif len(sys.argv) == 3 and sys.argv[1] == "locate-video":
        print(json.dumps(locate_video(dest, sys.argv[2])))
    elif len(sys.argv) == 3 and sys.argv[1] == "recover-still":
        sys.stdout.buffer.write(recover_still(dest, sys.argv[2]))
    elif len(sys.argv) == 3:
        print(json.dumps({"removed": cleanup(dest, *sys.argv[1:])}))

