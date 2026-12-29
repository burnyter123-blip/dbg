use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::os::unix::fs::{PermissionsExt, symlink};
use std::path::Path;
use std::process::{Command, exit};
use std::{env, fs};

type Names = BTreeSet<String>;

const MOVABLE: [&str; 5] = ["/usr/bin/", "/usr/sbin/", "/usr/lib/", "/usr/libexec/", "/usr/share/"];
const STAYING: [&str; 11] = [
    "systemd", "udev", "modules", "tmpfiles.d", "sysusers.d", "sysctl.d", "environment.d", "pam.d", "modprobe.d",
    "modules-load.d", "firmware",
];
const COMMAND_FOLDERS: [&str; 2] = ["/usr/bin", "/usr/sbin"];
const STUB: &str = "/usr/local/bin/rescue-pack";

struct Pack {
    name: String,
    needs: Vec<String>,
    items: Vec<String>,
}

impl Pack {
    fn may_use(&self, other: &str) -> bool {
        self.name == other || self.needs.iter().any(|need| need == other)
    }

    fn marked(&self, mark: char) -> Vec<&str> {
        self.items.iter().filter_map(|item| item.strip_prefix(mark)).collect()
    }

    fn paths(&self) -> impl Iterator<Item = &String> {
        self.items.iter().filter(|item| item.starts_with('/'))
    }

    fn packages(&self) -> impl Iterator<Item = &String> {
        self.items.iter().filter(|item| !item.starts_with(['/', '-', '!']))
    }
}

#[derive(Default)]
struct Packages {
    needs: BTreeMap<String, Vec<Vec<String>>>,
    providers: HashMap<String, Vec<String>>,
}

impl Packages {
    fn read(status: &str) -> Self {
        let mut packages = Self::default();
        for block in status.split("\n\n") {
            let fields: HashMap<_, _> =
                block.lines().filter(|line| !line.starts_with(' ')).filter_map(|line| line.split_once(": ")).collect();
            if !fields.get("Status").is_some_and(|status| status.contains(" installed")) {
                continue;
            }
            let list = |key| fields.get(key).into_iter().flat_map(|text| text.split(", "));
            let name = fields["Package"].to_string();
            let needs = list("Pre-Depends").chain(list("Depends"));
            packages.needs.insert(name.clone(), needs.map(|group| group.split('|').map(bare_name).collect()).collect());
            for given in [name.clone()].into_iter().chain(list("Provides").map(bare_name)) {
                packages.providers.entry(given).or_default().push(name.clone());
            }
        }
        packages
    }

    fn needed_by<'a>(&self, names: impl Iterator<Item = &'a String>) -> Names {
        let mut found = Names::new();
        let mut waiting: Vec<_> = names.cloned().collect();
        while let Some(name) = waiting.pop() {
            if found.insert(name.clone()) {
                let chosen = self.needs[&name].iter().filter_map(|choices| choices.iter().find_map(|one| self.providers.get(one)));
                waiting.extend(chosen.map(|providers| providers[0].clone()));
            }
        }
        found
    }
}

struct System {
    root: String,
    moved: BTreeMap<String, String>,
    deleted: Names,
}

impl System {
    fn at(&self, path: &str) -> String {
        format!("{}{path}", self.root)
    }

    fn is_link(&self, path: &str) -> bool {
        Path::new(&self.at(path)).is_symlink()
    }

    fn is_file(&self, path: &str) -> bool {
        Path::new(&self.at(path)).is_file() && !self.is_link(path)
    }

    fn may_move(&self, path: &str) -> bool {
        let stays = path.strip_prefix("/usr/lib/").is_some_and(|rest| STAYING.contains(&rest.split('/').next().unwrap()));
        MOVABLE.iter().any(|folder| path.starts_with(folder)) && !stays && self.is_file(path)
    }

    fn canonical(&self, path: &str) -> Option<String> {
        let (folder, name) = path.rsplit_once('/')?;
        let real = fs::canonicalize(self.at(folder) + "/").ok()?;
        Some(format!("{}/{name}", real.to_str()?.strip_prefix(&self.root)?))
    }

    fn target_of(&self, path: &str) -> Option<String> {
        let mut path = self.canonical(path)?;
        for _ in 0..20 {
            if self.moved.contains_key(&path) || !self.is_link(&path) {
                break;
            }
            let link = fs::read_link(self.at(&path)).ok()?;
            let folder = Path::new(&path).parent()?;
            path = self.canonical(folder.join(link).to_str()?)?;
        }
        Some(path)
    }

    fn files_at(&self, pattern: &str) -> Vec<String> {
        let mut places = vec![String::new()];
        for part in pattern.split('/').skip(1) {
            places = places.iter().flat_map(|place| {
                let names = if part.contains('*') { names_in(&self.at(place)) } else { vec![part.to_string()] };
                names.into_iter().filter(|name| matches(name, part)).map(move |name| format!("{place}/{name}"))
            }).collect();
        }
        places.iter().flat_map(|place| files_below(&self.at(place))).map(|path| path[self.root.len()..].to_string()).collect()
    }

    fn delete(&mut self, path: &str) {
        if self.is_file(path) || self.is_link(path) {
            fs::remove_file(self.at(path)).unwrap();
            self.deleted.insert(base_name(path).to_string());
        }
    }

    fn library_folder(&self) -> String {
        let name = names_in(&self.at("/usr/lib")).into_iter().find(|name| name.ends_with("-linux-gnu"));
        format!("/usr/lib/{}", name.unwrap())
    }

    fn drop_unneeded_libraries(&mut self, packs: &[Pack]) {
        let folder = self.library_folder();
        let mut unneeded = Names::new();
        for pack in packs.iter().filter(|pack| !pack.needs.is_empty()) {
            let staying: Names = pack.paths().flat_map(|item| self.files_at(item)).collect();
            unneeded.extend(self.moved.iter().filter(|(path, home)| {
                **home == pack.name && path.rsplit_once('/').unwrap().0 == folder && path.contains(".so") && !staying.contains(*path)
            }).map(|(path, _)| path.clone()));
        }
        let entries: Vec<_> = names_in(&self.at(&folder)).into_iter().filter(|name| name.contains(".so"))
            .filter_map(|name| Some((self.target_of(&format!("{folder}/{name}"))?, name))).collect();
        let homes: HashMap<_, _> = entries.iter().map(|(target, name)| (name, target)).collect();
        let mut needs: HashMap<String, Vec<String>> = HashMap::new();
        for (place, library) in needed_libraries(files_below(&self.at("/usr"))) {
            needs.entry(place[self.root.len()..].to_string()).or_default().push(library);
        }
        let mut waiting: Vec<_> = needs.keys().filter(|path| !unneeded.contains(*path)).collect();
        while let Some(path) = waiting.pop() {
            for home in needs.get(path).into_iter().flatten().filter_map(|library| homes.get(library)) {
                if unneeded.remove(*home) {
                    waiting.push(home);
                }
            }
        }
        for (target, name) in entries.iter().filter(|(target, _)| unneeded.contains(target)) {
            self.delete(&format!("{folder}/{name}"));
            self.delete(target);
            self.moved.remove(target);
        }
        println!("nothing needs: {}", unneeded.iter().map(|path| base_name(path)).collect::<Vec<_>>().join(" "));
    }

    fn check_libraries(&self, packs: &[Pack], packs_folder: &str) {
        let mut homes: HashMap<_, _> = self.moved.iter().map(|(path, pack)| (base_name(path).to_string(), pack)).collect();
        for folder in names_in(&self.at("/usr/lib")).iter().filter(|name| name.ends_with("-linux-gnu")).map(|name| format!("/usr/lib/{name}"))
            .chain(["/usr/lib".to_string()])
        {
            for entry in names_in(&self.at(&folder)).into_iter().filter(|name| name.contains(".so")) {
                if let Some(pack) = self.target_of(&format!("{folder}/{entry}")).and_then(|target| self.moved.get(&target)) {
                    homes.insert(entry, pack);
                }
            }
        }
        let mut wrong = Vec::new();
        let mut check = |pack: Option<&Pack>, files: Vec<String>| {
            for (place, library) in needed_libraries(files) {
                if let Some(home) = homes.get(&library).filter(|home| pack.is_none_or(|pack| !pack.may_use(home))) {
                    wrong.push(format!("{place} needs {library} of the pack {home}"));
                }
                if self.deleted.contains(&library) {
                    wrong.push(format!("{place} needs {library}, which is left out"));
                }
            }
        };
        check(None, ["bin", "sbin", "lib"].iter().flat_map(|top| files_below(&self.at(&format!("/usr/{top}")))).collect());
        for pack in packs {
            let files = self.moved.iter().filter(|(_, name)| **name == pack.name);
            check(Some(pack), files.map(|(path, name)| format!("{packs_folder}/{name}{path}")).collect());
        }
        if !wrong.is_empty() {
            fail(&wrong.join("\n"));
        }
    }
}

fn main() {
    let [root, packs_file, packs_folder] = env::args().skip(1).collect::<Vec<_>>().try_into().expect("SYSTEM PACKS TARGET");
    let mut system = System { root, moved: BTreeMap::new(), deleted: Names::new() };
    let packages = Packages::read(&read(&system.at("/var/lib/dpkg/status")));
    let states = read(&system.at("/var/lib/apt/extended_states"));
    let automatic: Names = states.split("\n\n").filter(|block| block.contains("Auto-Installed: 1"))
        .filter_map(|block| block.lines().find_map(|line| line.strip_prefix("Package: "))).map(String::from).collect();
    let modules = format!("/usr/lib/modules/{}/", names_in(&system.at("/usr/lib/modules"))[0]);
    let packs = read_packs(&read(&packs_file), &modules);

    let chosen: Names = packs.iter().flat_map(Pack::packages).cloned().collect();
    let unknown: Vec<_> = chosen.iter().filter(|name| !packages.needs.contains_key(*name)).cloned().collect();
    if !unknown.is_empty() {
        fail(&format!("not installed: {}", unknown.join(" ")));
    }
    for pack in &packs {
        let staying: Names = pack.paths().flat_map(|item| system.files_at(item)).collect();
        let unwanted: Names = pack.marked('!').into_iter().flat_map(|item| system.files_at(item)).collect();
        for path in &unwanted - &staying {
            system.delete(&path);
        }
    }
    let core = &packages.needed_by(packages.needs.keys().filter(|name| !automatic.contains(*name) && !chosen.contains(*name))) - &chosen;
    let needs: Vec<_> = packs.iter().map(|pack| &packages.needed_by(pack.packages()) - &core).collect();
    let mut shared = Names::new();
    for (pack, needed) in packs.iter().zip(&needs) {
        for package in needed {
            let is_first = packs.iter().zip(&needs).filter(|(_, needed)| needed.contains(package)).all(|(other, _)| other.may_use(&pack.name));
            if pack.items.contains(package) || is_first && !chosen.contains(package) {
                for path in files_of(&system, package) {
                    system.moved.insert(path, pack.name.clone());
                }
            } else if !chosen.contains(package) && !packs.iter().any(|other| other.name != pack.name && pack.may_use(&other.name)) {
                shared.insert(package.clone());
            }
        }
    }
    println!("in the core because several packs need them: {}", shared.into_iter().collect::<Vec<_>>().join(" "));

    let drivers = read(&system.at(&format!("{modules}modules.dep")));
    for pack in &packs {
        let kept = pack.marked('-');
        for item in pack.paths() {
            let mut found: Names = system.files_at(item).into_iter().filter(|path| system.is_file(path)).collect();
            let staying: Names = found.iter().filter(|path| kept.iter().any(|pattern| matches(path, pattern))).cloned().collect();
            for (driver, others) in drivers.lines().filter_map(|line| line.split_once(':')) {
                if staying.contains(&format!("{modules}{driver}")) {
                    others.split_whitespace().for_each(|other| { found.remove(&format!("{modules}{other}")); });
                }
            }
            system.moved.extend((&found - &staying).into_iter().map(|path| (path, pack.name.clone())));
        }
    }

    system.drop_unneeded_libraries(&packs);

    let mut commands = BTreeMap::new();
    for folder in COMMAND_FOLDERS {
        for entry in names_in(&system.at(folder)) {
            if let Some((path, pack)) = system.target_of(&format!("{folder}/{entry}")).and_then(|target| system.moved.get_key_value(&target)) {
                commands.insert(entry, format!("{pack}\t{path}"));
            }
        }
    }
    for (path, pack) in &system.moved {
        let place = format!("{packs_folder}/{pack}{path}");
        let folder = path.rsplit_once('/').unwrap().0;
        fs::create_dir_all(Path::new(&place).parent().unwrap()).unwrap();
        fs::rename(system.at(path), place).unwrap();
        let target = if COMMAND_FOLDERS.contains(&folder) { STUB.to_string() } else { format!("/run/packs/{pack}{path}") };
        symlink(target, system.at(path)).unwrap();
    }
    system.check_libraries(&packs, &packs_folder);
    let lines: String = commands.iter().map(|(command, place)| format!("{command}\t{place}\n")).collect();
    fs::write(system.at("/usr/local/share/rescue/pack-commands"), lines).unwrap();
}

fn read_packs(text: &str, modules: &str) -> Vec<Pack> {
    let mut packs: Vec<Pack> = Vec::new();
    for line in text.lines() {
        if line.starts_with(' ') {
            let items = line.split_whitespace().map(|item| if item == "kernel" { format!("{modules}kernel") } else { item.to_string() });
            packs.last_mut().unwrap().items.extend(items);
        } else {
            let mut fields = line.split('\t');
            let name = fields.next().unwrap().to_string();
            packs.push(Pack { name, needs: fields.nth(1).into_iter().flat_map(str::split_whitespace).map(String::from).collect(), items: Vec::new() });
        }
    }
    packs
}

fn files_of(system: &System, package: &str) -> Names {
    let folder = system.at("/var/lib/dpkg/info");
    names_in(&folder).iter()
        .filter(|name| name.strip_suffix(".list").is_some_and(|name| name.split(':').next() == Some(package)))
        .flat_map(|name| read(&format!("{folder}/{name}")).lines().filter_map(|path| system.canonical(path)).collect::<Vec<_>>())
        .filter(|path| system.may_move(path))
        .collect()
}

fn needed_libraries(files: Vec<String>) -> Vec<(String, String)> {
    let programs = files.into_iter().filter(|path| fs::symlink_metadata(path).is_ok_and(|about| {
        about.is_file() && (path.ends_with(".so") || path.contains(".so.") || about.permissions().mode() & 0o111 != 0)
    }));
    let answer = Command::new("readelf").args(["-d", "/dev/null"]).args(programs).output().unwrap().stdout;
    let mut place = "";
    let mut found = Vec::new();
    for line in String::from_utf8_lossy(&answer).lines() {
        if let Some(path) = line.strip_prefix("File: ") {
            place = path;
        } else if let Some((_, library)) = line.split_once("(NEEDED)").and_then(|(_, rest)| rest.split_once('[')) {
            found.push((place.to_string(), library.trim_end_matches(']').to_string()));
        }
    }
    found
}

fn files_below(place: &str) -> Vec<String> {
    let path = Path::new(place);
    if path.is_symlink() || !path.is_dir() {
        return vec![place.to_string()];
    }
    names_in(place).iter().flat_map(|name| files_below(&format!("{place}/{name}"))).collect()
}

fn names_in(folder: &str) -> Vec<String> {
    let entries = fs::read_dir(folder).unwrap_or_else(|error| fail(&format!("{folder}: {error}")));
    let mut names: Vec<_> = entries.map(|entry| entry.unwrap().file_name().into_string().unwrap()).collect();
    names.sort();
    names
}

fn matches(text: &str, pattern: &str) -> bool {
    match pattern.split_once('*') {
        None => text == pattern,
        Some((start, rest)) => text.strip_prefix(start)
            .is_some_and(|text| text.char_indices().any(|(at, _)| matches(&text[at..], rest)) || matches("", rest)),
    }
}

fn bare_name(text: &str) -> String {
    text.split([' ', ':']).find(|part| !part.is_empty()).unwrap_or_default().to_string()
}

fn base_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap()
}

fn read(path: &str) -> String {
    fs::read_to_string(path).unwrap_or_else(|error| fail(&format!("{path}: {error}")))
}

fn fail(text: &str) -> ! {
    eprintln!("split: {text}");
    exit(1)
}
