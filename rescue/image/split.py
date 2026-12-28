import fnmatch
import glob
import os
import pathlib
import re
import subprocess
import sys

root, packs_file, packs_folder = sys.argv[1:]
movable = ("/usr/bin/", "/usr/sbin/", "/usr/lib/", "/usr/libexec/", "/usr/share/")
staying = ("systemd", "udev", "modules", "tmpfiles.d", "sysusers.d", "sysctl.d", "environment.d", "pam.d", "modprobe.d",
           "modules-load.d", "firmware")
command_folders = ("/usr/bin", "/usr/sbin")
stub = "/usr/local/bin/rescue-pack"


def read_packages():
    packages, providers = {}, {}
    for block in pathlib.Path(root + "/var/lib/dpkg/status").read_text().split("\n\n"):
        fields = dict(line.split(": ", 1) for line in block.splitlines() if ": " in line and line[0] != " ")
        if " installed" not in fields.get("Status", ""):
            continue
        name = fields["Package"]
        groups = ", ".join(fields[key] for key in ("Pre-Depends", "Depends") if key in fields)
        packages[name] = [[choice.split()[0].split(":")[0] for choice in group.split("|")]
                          for group in groups.split(", ") if group]
        for given in [name] + [word.split()[0] for word in fields.get("Provides", "").split(", ") if word]:
            providers.setdefault(given, []).append(name)
    return packages, providers


def read_automatic():
    states = pathlib.Path(root + "/var/lib/apt/extended_states").read_text().split("\n\n")
    return {block.split("Package: ", 1)[1].split("\n", 1)[0] for block in states if "Auto-Installed: 1" in block}


def needed_by(names):
    found, waiting = set(), list(names)
    while waiting:
        name = waiting.pop()
        if name in found:
            continue
        found.add(name)
        for choices in packages[name]:
            waiting += next(([given for given in providers[choice][:1]] for choice in choices if choice in providers), [])
    return found


def canonical(path):
    folder, name = os.path.split(path)
    real = os.path.realpath(root + folder)
    return real[len(os.path.realpath(root)):] + "/" + name


def files_of(package):
    lists = glob.glob(f"{root}/var/lib/dpkg/info/{package}.list") + glob.glob(f"{root}/var/lib/dpkg/info/{package}:*.list")
    return {canonical(line) for path in lists for line in pathlib.Path(path).read_text().splitlines()}


def is_file(path):
    return os.path.isfile(root + path) and not os.path.islink(root + path)


def may_move(path):
    parts = path.split("/")
    return path.startswith(movable) and not (parts[2] == "lib" and parts[3] in staying) and is_file(path)


def files_at(pattern):
    for place in glob.glob(root + pattern):
        inside = [os.path.join(folder, name) for folder, _, names in os.walk(place) for name in names]
        yield from (path[len(root):] for path in inside or [place])


def target_of(path):
    for _ in range(20):
        path = canonical(path)
        if path in moved or not os.path.islink(root + path):
            return path
        link = os.readlink(root + path)
        path = link if link.startswith("/") else os.path.normpath(os.path.join(os.path.dirname(path), link))
    return path


def with_needed_drivers(kept):
    needs = {}
    for line in pathlib.Path(root + modules + "modules.dep").read_text().splitlines():
        driver, others = line.split(":")
        needs[modules + driver] = [modules + other for other in others.split()]
    return kept | {other for path in kept for other in needs.get(path, [])}


def read_libraries(places):
    names = [place for place in places if re.search(r"\.so($|\.)", place) or os.access(place, os.X_OK)]
    answer = subprocess.run(["readelf", "-d", *names], capture_output=True, text=True).stdout
    for part in answer.split("\nFile: ")[1:]:
        yield part.split("\n", 1)[0], re.findall(r"\(NEEDED\).*\[(.*)\]", part)


def check_libraries():
    homes, wrong = {}, []
    for path, name in moved.items():
        homes[os.path.basename(path)] = name
    for folder in [path[len(root):] for path in glob.glob(root + "/usr/lib/*-linux-gnu")] + ["/usr/lib"]:
        for entry in os.listdir(root + folder):
            target = target_of(f"{folder}/{entry}")
            if ".so" in entry and target in moved:
                homes[entry] = moved[target]
    places = {None: [os.path.join(folder, name) for top in ("bin", "sbin", "lib") for folder, _, names in os.walk(f"{root}/usr/{top}")
                     for name in names if not os.path.islink(os.path.join(folder, name))]}
    for name, _, _ in packs:
        places[name] = [f"{packs_folder}/{name}{path}" for path in moved if moved[path] == name]
    for name, files in places.items():
        for place, libraries in read_libraries(files):
            wrong += [f"{place} needs {library} of the pack {homes[library]}" for library in libraries
                      if homes.get(library, name) != name]
    if wrong:
        sys.exit("split.py: " + "\n".join(wrong))


packages, providers = read_packages()
automatic = read_automatic()
packs = []
modules = "/usr/lib/modules/" + os.listdir(root + "/usr/lib/modules")[0] + "/"
for line in pathlib.Path(packs_file).read_text().splitlines():
    if line[0] != " ":
        packs.append((line.split("\t")[0], line.split("\t")[1], []))
    else:
        packs[-1][2].extend(modules + item if item == "kernel" else item for item in line.split())
chosen = {item for _, _, items in packs for item in items if item[0] not in "/-"}
unknown = chosen - packages.keys()
if unknown:
    sys.exit(f"split.py: not installed: {' '.join(sorted(unknown))}")
core = needed_by(name for name in packages if name not in automatic and name not in chosen) - chosen
needs = {name: needed_by(item for item in items if item[0] not in "/-") for name, _, items in packs}
owner = {}
for name, _, items in packs:
    for package in needs[name] - core:
        users = [other for other in needs if package in needs[other]]
        if package in items or (len(users) == 1 and package not in chosen):
            owner[package] = name
shared = {package for name in needs for package in needs[name]} - core - owner.keys()
print("in the core because several packs need them:", *sorted(shared))

moved = {}
for package, name in owner.items():
    moved.update((path, name) for path in files_of(package) if may_move(path))
for name, _, items in packs:
    patterns = [item[1:] for item in items if item[0] == "-"]
    for item in items:
        if item[0] == "/":
            found = {path for path in files_at(item) if is_file(path)}
            kept = {path for path in found if any(fnmatch.fnmatch(path, pattern) for pattern in patterns)}
            moved.update((path, name) for path in found - with_needed_drivers(kept))

commands = {}
for folder in command_folders:
    for entry in sorted(os.listdir(root + folder)):
        target = target_of(f"{folder}/{entry}")
        if target in moved:
            commands[entry] = (moved[target], target)

for path, name in moved.items():
    place = pathlib.Path(f"{packs_folder}/{name}{path}")
    place.parent.mkdir(parents=True, exist_ok=True)
    os.rename(root + path, place)
    is_command = os.path.dirname(path) in command_folders
    os.symlink(stub if is_command else f"/run/packs/{name}{path}", root + path)

check_libraries()
lines = "".join(f"{command}\t{name}\t{path}\n" for command, (name, path) in sorted(commands.items()))
pathlib.Path(root + "/usr/local/share/rescue/pack-commands").write_text(lines)
