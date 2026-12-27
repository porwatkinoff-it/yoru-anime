// Декодирование видео на видеокарте в Linux (VA-API). Сами декодеры есть в GStreamer, но им мешают две вещи:
// 1. В AppImage лежит libva той Ubuntu, на которой он собран. Свежий драйвер видеокарты она не загружает, да и ищет
//    его в папке Ubuntu. Поэтому, если в системе есть libva не старее нашей, процесс страницы берёт системную.
// 2. SteamOS для всех задаёт LIBVA_DRIVER_NAME=radeonsi, даже когда видеокарта Intel. Чужой драйвер не запускается.
// Если что-то не сошлось, всё остаётся как было: видео декодирует процессор.
use std::{
    env, fs,
    io::Read,
    path::{Path, PathBuf},
};

const PRELOAD: &str = "LD_PRELOAD";
const DRIVER: &str = "LIBVA_DRIVER_NAME";
/// Версия libva в Ubuntu 24.04, где собирается AppImage (libva.so.2.2000.0). Более старая системная может не
/// содержать нужных функций.
const BUNDLED: u32 = 2000;

/// Вызывать в самом начале main, пока нет других потоков: меняет переменные окружения.
pub fn prepare() {
    if let Ok(name) = env::var(DRIVER) {
        if wrong_driver(&name, &gpu_vendors()) { env::remove_var(DRIVER); }
    }
    let Some(appdir) = env::var_os("APPDIR") else { return };
    if !Path::new(&appdir).join("usr/lib/libva.so.2").exists() { return; }
    let Some(libs) = system_libva() else { return };
    let old = env::var(PRELOAD).unwrap_or_default();
    if old.contains("libva.so.2") { return; }
    let mut list: Vec<String> = libs.iter().map(|p| p.to_string_lossy().into_owned()).collect();
    if !old.is_empty() { list.push(old); }
    env::set_var(PRELOAD, list.join(" "));
}

fn gpu_vendors() -> Vec<String> {
    let Ok(cards) = fs::read_dir("/sys/class/drm") else { return Vec::new() };
    cards
        .flatten()
        .filter(|c| c.file_name().to_string_lossy().starts_with("renderD"))
        .filter_map(|c| fs::read_to_string(c.path().join("device/vendor")).ok())
        .map(|v| v.trim().to_string())
        .collect()
}

/// Драйвер из переменной точно не подходит ни к одной видеокарте. Незнакомые имена не трогаем.
fn wrong_driver(name: &str, vendors: &[String]) -> bool {
    let vendor = match name {
        "radeonsi" | "r600" => "0x1002",
        "iHD" | "i965" => "0x8086",
        "nvidia" | "nouveau" => "0x10de",
        _ => return false,
    };
    !vendors.is_empty() && !vendors.iter().any(|v| v == vendor)
}

fn system_libva() -> Option<Vec<PathBuf>> {
    let multiarch = format!("/usr/lib/{}-linux-gnu", env::consts::ARCH);
    ["/usr/lib64", &multiarch, "/usr/lib"].iter().find_map(|dir| {
        let libs: Vec<PathBuf> = ["libva.so.2", "libva-drm.so.2", "libva-x11.so.2"].iter().map(|n| Path::new(dir).join(n)).collect();
        libs.iter().all(|l| usable(l)).then_some(libs)
    })
}

fn usable(lib: &Path) -> bool {
    let Ok(real) = lib.canonicalize() else { return false };
    real.file_name().and_then(|n| version(&n.to_string_lossy())).is_some_and(|v| v >= BUNDLED) && native(&real)
}

/// libva-x11.so.2.2400.0 → 2400
fn version(file: &str) -> Option<u32> { file.split_once(".so.2.")?.1.split('.').next()?.parse().ok() }

/// Библиотека той же архитектуры, что и программа (в /usr/lib бывают 32-битные).
fn native(lib: &Path) -> bool {
    let machine = match env::consts::ARCH { "x86_64" => 62, "aarch64" => 183, _ => return false };
    let mut head = [0u8; 20];
    fs::File::open(lib).and_then(|mut f| f.read_exact(&mut head)).is_ok() && head.starts_with(b"\x7fELF\x02") && head[18] == machine && head[19] == 0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn driver_is_dropped_only_when_it_cannot_fit() {
        let v = |ids: &[&str]| ids.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert!(wrong_driver("radeonsi", &v(&["0x8086"])));
        assert!(wrong_driver("iHD", &v(&["0x1002"])));
        assert!(!wrong_driver("radeonsi", &v(&["0x8086", "0x1002"])));
        assert!(!wrong_driver("radeonsi", &v(&[])));
        assert!(!wrong_driver("virtio_gpu", &v(&["0x8086"])));
    }

    #[test]
    fn libva_version_comes_from_the_file_name() {
        assert_eq!(version("libva.so.2.2400.0"), Some(2400));
        assert_eq!(version("libva-x11.so.2.1700.0"), Some(1700));
        assert_eq!(version("libva.so.2"), None);
        assert_eq!(version("libva.so.1.4000.0"), None);
    }
}
