// Moteur de capture d'un écran ou d'une fenêtre (Windows : GDI ; macOS : CoreGraphics), sans dépendance à l'appli.
use image::{codecs::jpeg::JpegEncoder, imageops, RgbImage};
use std::time::{Duration, Instant};

/// Assez grand pour garder lisible le texte d'un écran très large (5120 × 1440).
const COTE_MAX: u32 = 5120;
const QUALITE_JPEG: u8 = 80;
/// Le SaaS refuse au-delà de 6 Mo : on réduit l'image avant.
const OCTETS_MAX: usize = 4 * 1024 * 1024;
const VIGNETTE: (u32, u32) = (320, 200);
const FENETRES_MAX: usize = 40;
/// Des applications lentes à se dessiner ne doivent pas bloquer le choix : on propose ce qui est déjà prêt.
const DELAI_MAX: Duration = Duration::from_secs(6);
/// En dessous, ce n'est pas une fenêtre utile (outils flottants, fenêtres techniques).
const COTE_MIN: u32 = 80;

pub struct Source {
    pub id: String,
    pub ecran: bool,
    pub nom: String,
    pub largeur: u32,
    pub hauteur: u32,
    pub vignette: Vec<u8>,
}

/// Les écrans (le principal d'abord), puis les fenêtres visibles, de la plus récente à la plus ancienne.
pub fn sources() -> Vec<Source> {
    let debut = Instant::now();
    let mut liste = Vec::new();
    for (i, e) in sys::ecrans().into_iter().enumerate() {
        if let Ok(img) = sys::capture_ecran(&e) {
            let nom = if i == 0 { "Écran principal".to_owned() } else { format!("Écran {}", i + 1) };
            ajouter(&mut liste, format!("ecran:{}", i), true, nom, img);
        }
    }
    for (id, nom) in sys::fenetres().into_iter().take(FENETRES_MAX) {
        if debut.elapsed() > DELAI_MAX {
            break;
        }
        // Une fenêtre qui refuse la capture (programme lancé en administrateur…) n'est pas proposée.
        if let Ok(img) = sys::capture_fenetre(id) {
            if img.width() >= COTE_MIN && img.height() >= COTE_MIN {
                ajouter(&mut liste, format!("fenetre:{}", id), false, nom, img);
            }
        }
    }
    liste
}

fn ajouter(liste: &mut Vec<Source>, id: String, ecran: bool, nom: String, img: RgbImage) {
    let (largeur, hauteur) = img.dimensions();
    let (l, h) = tenir_dans(largeur, hauteur, VIGNETTE.0, VIGNETTE.1);
    if let Ok(vignette) = jpeg(&imageops::thumbnail(&img, l, h)) {
        liste.push(Source { id, ecran, nom, largeur, hauteur, vignette });
    }
}

/// `ecran:<rang>`, `fenetre:<identifiant>`, ou vide pour l'écran principal.
pub fn capture(id: &str) -> Result<Vec<u8>, String> {
    let img = if let Some(f) = id.strip_prefix("fenetre:") {
        sys::capture_fenetre(f.parse().map_err(|_| "identifiant de fenêtre invalide")?)?
    } else {
        let rang: usize = match id.strip_prefix("ecran:") {
            Some(r) => r.parse().map_err(|_| "identifiant d'écran invalide")?,
            None if id.is_empty() => 0,
            None => return Err("source inconnue".into()),
        };
        let ecrans = sys::ecrans();
        sys::capture_ecran(ecrans.get(rang).ok_or("écran introuvable")?)?
    };
    encoder(img)
}

fn encoder(mut img: RgbImage) -> Result<Vec<u8>, String> {
    let (l, h) = tenir_dans(img.width(), img.height(), COTE_MAX, COTE_MAX);
    if (l, h) != img.dimensions() {
        img = imageops::resize(&img, l, h, imageops::FilterType::Triangle);
    }
    loop {
        let sortie = jpeg(&img)?;
        if sortie.len() <= OCTETS_MAX || img.width() < 800 {
            return Ok(sortie);
        }
        let (l, h) = (img.width() * 3 / 4, (img.height() * 3 / 4).max(1));
        img = imageops::resize(&img, l, h, imageops::FilterType::Triangle);
    }
}

fn jpeg(img: &RgbImage) -> Result<Vec<u8>, String> {
    let mut sortie = Vec::new();
    JpegEncoder::new_with_quality(&mut sortie, QUALITE_JPEG)
        .encode_image(img)
        .map_err(|e| e.to_string())?;
    Ok(sortie)
}

fn tenir_dans(l: u32, h: u32, max_l: u32, max_h: u32) -> (u32, u32) {
    let r = (max_l as f64 / l.max(1) as f64).min(max_h as f64 / h.max(1) as f64).min(1.0);
    (((l as f64 * r) as u32).max(1), ((h as f64 * r) as u32).max(1))
}

/// Tampon BGRA (`pas` octets par ligne) → RGB, limité au rectangle utile (x, y, largeur, hauteur).
fn bgra_vers_rgb(data: &[u8], pas: usize, (x, y, l, h): (usize, usize, usize, usize)) -> Result<RgbImage, String> {
    if l == 0 || h == 0 || pas < (x + l) * 4 || data.len() < pas * (y + h - 1) + (x + l) * 4 {
        return Err("image vide ou incomplète".into());
    }
    let mut rgb = Vec::with_capacity(l * h * 3);
    for ligne in y..y + h {
        let debut = ligne * pas + x * 4;
        for p in data[debut..debut + l * 4].chunks_exact(4) {
            rgb.extend_from_slice(&[p[2], p[1], p[0]]);
        }
    }
    RgbImage::from_raw(l as u32, h as u32, rgb).ok_or_else(|| "image incomplète".into())
}

#[cfg(target_os = "windows")]
mod sys {
    use super::{bgra_vers_rgb, COTE_MIN};
    use image::RgbImage;
    use std::{mem, ptr};
    use winapi::{
        shared::{
            minwindef::{BOOL, DWORD, LPARAM, TRUE},
            windef::{HBITMAP, HDC, HGDIOBJ, HMONITOR, HWND, LPRECT, RECT},
        },
        um::{dwmapi::DwmGetWindowAttribute, processthreadsapi::GetCurrentProcessId, wingdi::*, winuser::*},
    };

    const DWMWA_EXTENDED_FRAME_BOUNDS: DWORD = 9;
    const DWMWA_CLOAKED: DWORD = 14;
    /// Rendu complet, y compris les fenêtres dessinées par la carte graphique (navigateurs, Office…).
    const PW_RENDERFULLCONTENT: u32 = 2;

    /// Image en mémoire dans laquelle GDI dessine ; tout est libéré à la fin.
    struct Toile {
        ecran: HDC,
        dc: HDC,
        bitmap: HBITMAP,
        ancien: HGDIOBJ,
        bits: *const u8,
        l: usize,
        h: usize,
    }

    impl Toile {
        fn new(l: i32, h: i32) -> Result<Self, String> {
            if l <= 0 || h <= 0 {
                return Err("zone vide".into());
            }
            unsafe {
                let ecran = GetDC(ptr::null_mut());
                if ecran.is_null() {
                    return Err("écran inaccessible (session verrouillée ?)".into());
                }
                let dc = CreateCompatibleDC(ecran);
                let mut info: BITMAPINFO = mem::zeroed();
                info.bmiHeader.biSize = mem::size_of::<BITMAPINFOHEADER>() as _;
                info.bmiHeader.biWidth = l;
                info.bmiHeader.biHeight = -h; // de haut en bas
                info.bmiHeader.biPlanes = 1;
                info.bmiHeader.biBitCount = 32;
                info.bmiHeader.biCompression = BI_RGB;
                let mut bits = ptr::null_mut();
                let bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &mut bits, ptr::null_mut(), 0);
                if dc.is_null() || bitmap.is_null() || bits.is_null() {
                    if !bitmap.is_null() {
                        DeleteObject(bitmap as _);
                    }
                    if !dc.is_null() {
                        DeleteDC(dc);
                    }
                    ReleaseDC(ptr::null_mut(), ecran);
                    return Err("mémoire d'image refusée".into());
                }
                let ancien = SelectObject(dc, bitmap as _);
                Ok(Self { ecran, dc, bitmap, ancien, bits: bits as _, l: l as _, h: h as _ })
            }
        }

        fn image(&self, zone: (usize, usize, usize, usize)) -> Result<RgbImage, String> {
            let data = unsafe {
                GdiFlush();
                std::slice::from_raw_parts(self.bits, self.l * self.h * 4)
            };
            bgra_vers_rgb(data, self.l * 4, zone)
        }
    }

    impl Drop for Toile {
        fn drop(&mut self) {
            unsafe {
                SelectObject(self.dc, self.ancien);
                DeleteObject(self.bitmap as _);
                DeleteDC(self.dc);
                ReleaseDC(ptr::null_mut(), self.ecran);
            }
        }
    }

    pub struct Ecran {
        zone: RECT,
        principal: bool,
    }

    unsafe extern "system" fn sur_ecran(m: HMONITOR, _: HDC, _: LPRECT, p: LPARAM) -> BOOL {
        let mut info: MONITORINFO = mem::zeroed();
        info.cbSize = mem::size_of::<MONITORINFO>() as _;
        if GetMonitorInfoW(m, &mut info) != 0 {
            (*(p as *mut Vec<Ecran>)).push(Ecran {
                zone: info.rcMonitor,
                principal: info.dwFlags & MONITORINFOF_PRIMARY != 0,
            });
        }
        TRUE
    }

    pub fn ecrans() -> Vec<Ecran> {
        let mut liste: Vec<Ecran> = Vec::new();
        unsafe {
            EnumDisplayMonitors(ptr::null_mut(), ptr::null(), Some(sur_ecran), &mut liste as *mut _ as LPARAM);
        }
        liste.sort_by_key(|e| !e.principal);
        liste
    }

    pub fn capture_ecran(e: &Ecran) -> Result<RgbImage, String> {
        let z = &e.zone;
        let toile = Toile::new(z.right - z.left, z.bottom - z.top)?;
        let ok = unsafe {
            BitBlt(toile.dc, 0, 0, toile.l as _, toile.h as _, toile.ecran, z.left, z.top, SRCCOPY | CAPTUREBLT)
        };
        if ok == 0 {
            return Err("copie de l'écran refusée (session verrouillée ?)".into());
        }
        toile.image((0, 0, toile.l, toile.h))
    }

    unsafe fn attribut_dwm<T>(h: HWND, attribut: DWORD, defaut: T) -> T {
        let mut v = defaut;
        DwmGetWindowAttribute(h, attribut, &mut v as *mut T as _, mem::size_of::<T>() as _);
        v
    }

    unsafe extern "system" fn sur_fenetre(h: HWND, p: LPARAM) -> BOOL {
        // Une fenêtre bloquée ferait attendre PrintWindow sans fin ; une fenêtre réduite n'a pas d'image.
        if IsWindowVisible(h) == 0 || IsIconic(h) != 0 || IsHungAppWindow(h) != 0 {
            return TRUE;
        }
        let mut pid = 0;
        GetWindowThreadProcessId(h, &mut pid);
        let outil = GetWindowLongW(h, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW != 0;
        if pid == GetCurrentProcessId() || outil || attribut_dwm(h, DWMWA_CLOAKED, 0u32) != 0 {
            return TRUE;
        }
        let mut r: RECT = mem::zeroed();
        GetWindowRect(h, &mut r);
        if r.right - r.left < COTE_MIN as i32 || r.bottom - r.top < COTE_MIN as i32 {
            return TRUE;
        }
        let mut titre = [0u16; 512];
        let n = GetWindowTextW(h, titre.as_mut_ptr(), titre.len() as _);
        if n > 0 {
            (*(p as *mut Vec<(u64, String)>)).push((h as usize as u64, String::from_utf16_lossy(&titre[..n as usize])));
        }
        TRUE
    }

    pub fn fenetres() -> Vec<(u64, String)> {
        let mut liste: Vec<(u64, String)> = Vec::new();
        unsafe {
            EnumWindows(Some(sur_fenetre), &mut liste as *mut _ as LPARAM);
        }
        liste
    }

    pub fn capture_fenetre(id: u64) -> Result<RgbImage, String> {
        let h = id as usize as HWND;
        unsafe {
            if IsWindow(h) == 0 || IsIconic(h) != 0 || IsHungAppWindow(h) != 0 {
                return Err("fenêtre fermée, réduite ou bloquée".into());
            }
            let mut r: RECT = mem::zeroed();
            if GetWindowRect(h, &mut r) == 0 {
                return Err("fenêtre introuvable".into());
            }
            let toile = Toile::new(r.right - r.left, r.bottom - r.top)?;
            if PrintWindow(h, toile.dc, PW_RENDERFULLCONTENT) == 0 {
                return Err("la fenêtre refuse la capture".into());
            }
            // Bord visible de la fenêtre : on retire la marge invisible de redimensionnement de Windows 10 et 11.
            let v = attribut_dwm(h, DWMWA_EXTENDED_FRAME_BOUNDS, r);
            let (x, y) = ((v.left - r.left).max(0), (v.top - r.top).max(0));
            let (l, ht) = (v.right.min(r.right) - r.left - x, v.bottom.min(r.bottom) - r.top - y);
            if l <= 0 || ht <= 0 {
                return toile.image((0, 0, toile.l, toile.h));
            }
            toile.image((x as _, y as _, l as _, ht as _))
        }
    }
}

#[cfg(target_os = "macos")]
mod sys {
    use super::bgra_vers_rgb;
    use core_foundation::{
        array::CFArray,
        base::{CFType, TCFType},
        dictionary::CFDictionary,
        number::CFNumber,
        string::CFString,
    };
    use core_graphics::{
        display::{CGDisplay, CGPoint, CGRect, CGSize, CGWindowListCopyWindowInfo},
        image::CGImage,
    };
    use image::RgbImage;

    // Valeurs de CGWindow.h.
    const A_L_ECRAN: u32 = 1;
    const CETTE_FENETRE: u32 = 1 << 3;
    const SANS_LE_BUREAU: u32 = 1 << 4;
    const SANS_OMBRE: u32 = 1;

    pub struct Ecran(CGDisplay);

    pub fn ecrans() -> Vec<Ecran> {
        let principal = CGDisplay::main().id;
        let mut ids = CGDisplay::active_displays().unwrap_or_default();
        ids.sort_by_key(|id| *id != principal);
        ids.into_iter().map(|id| Ecran(CGDisplay::new(id))).collect()
    }

    pub fn capture_ecran(e: &Ecran) -> Result<RgbImage, String> {
        convertir(e.0.image().ok_or("copie de l'écran refusée")?)
    }

    pub fn fenetres() -> Vec<(u64, String)> {
        let moi = std::process::id() as i64;
        let brut = unsafe { CGWindowListCopyWindowInfo(A_L_ECRAN | SANS_LE_BUREAU, 0) };
        if brut.is_null() {
            return Vec::new();
        }
        let infos: CFArray<CFDictionary<CFString, CFType>> = unsafe { CFArray::wrap_under_create_rule(brut) };
        let mut liste = Vec::new();
        for w in infos.iter() {
            let nombre = |cle: &str| {
                w.find(&CFString::new(cle)).and_then(|v| v.downcast::<CFNumber>()).and_then(|n| n.to_i64())
            };
            let texte = |cle: &str| {
                w.find(&CFString::new(cle)).and_then(|v| v.downcast::<CFString>()).map(|s| s.to_string()).unwrap_or_default()
            };
            // Couche 0 : les fenêtres ordinaires (ni barre des menus, ni Dock, ni bulles).
            if nombre("kCGWindowLayer") != Some(0) || nombre("kCGWindowOwnerPID") == Some(moi) {
                continue;
            }
            let (appli, titre) = (texte("kCGWindowOwnerName"), texte("kCGWindowName"));
            let nom = match (appli.is_empty(), titre.is_empty()) {
                (_, true) => appli,
                (true, false) => titre,
                _ => format!("{} — {}", appli, titre),
            };
            if let (Some(id), false) = (nombre("kCGWindowNumber"), nom.is_empty()) {
                liste.push((id as u64, nom));
            }
        }
        liste
    }

    pub fn capture_fenetre(id: u64) -> Result<RgbImage, String> {
        // CGRectNull : la zone de la fenêtre elle-même.
        let zone = CGRect::new(&CGPoint::new(f64::INFINITY, f64::INFINITY), &CGSize::new(0.0, 0.0));
        convertir(CGDisplay::screenshot(zone, CETTE_FENETRE, id as u32, SANS_OMBRE).ok_or("la fenêtre refuse la capture")?)
    }

    fn convertir(img: CGImage) -> Result<RgbImage, String> {
        if img.bits_per_pixel() != 32 {
            return Err("format de pixels non géré".into());
        }
        let data = img.data();
        bgra_vers_rgb(data.bytes(), img.bytes_per_row(), (0, 0, img.width(), img.height()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dimensions() {
        assert_eq!(tenir_dans(5120, 1440, COTE_MAX, COTE_MAX), (5120, 1440));
        assert_eq!(tenir_dans(7680, 4320, 5120, 5120), (5120, 2880));
        assert_eq!(tenir_dans(1920, 1080, 320, 200), (320, 180));
        assert_eq!(tenir_dans(100, 50, 320, 200), (100, 50));
    }

    #[test]
    fn couleurs_marges_et_tampon_court() {
        // 2 × 2 avec 4 octets de bourrage par ligne ; on garde le pixel en bas à droite (B=1, G=2, R=3).
        let mut data = vec![0u8; 24];
        data[16..20].copy_from_slice(&[1, 2, 3, 255]);
        let img = bgra_vers_rgb(&data, 12, (1, 1, 1, 1)).unwrap();
        assert_eq!(img.get_pixel(0, 0).0, [3, 2, 1]);
        assert!(bgra_vers_rgb(&data[..16], 12, (0, 0, 2, 2)).is_err());
        assert!(bgra_vers_rgb(&data, 12, (0, 0, 0, 2)).is_err());
    }

    #[test]
    fn image_trop_lourde_reduite() {
        // Du bruit se compresse mal : sans réduction, l'image dépasserait la limite du SaaS.
        let mut g = 1u32;
        let img = RgbImage::from_fn(3000, 2000, |_, _| {
            g = g.wrapping_mul(1664525).wrapping_add(1013904223);
            image::Rgb([(g >> 24) as u8, (g >> 16) as u8, (g >> 8) as u8])
        });
        assert!(encoder(img).unwrap().len() <= OCTETS_MAX);
    }

    #[test]
    fn identifiants_refuses() {
        for id in ["ecran:99", "ecran:x", "fenetre:x", "autre"] {
            assert!(capture(id).is_err(), "{}", id);
        }
    }

    /// Vraie capture sur le poste qui lance les tests.
    #[test]
    fn capture_reelle() {
        let liste = sources();
        for s in &liste {
            println!("{} | {} | {}x{} | vignette {} o", s.id, s.nom, s.largeur, s.hauteur, s.vignette.len());
        }
        // Les Mac de la CI n'ont pas forcément le droit d'enregistrer l'écran.
        if cfg!(target_os = "windows") {
            assert!(liste.iter().any(|s| s.ecran), "aucun écran");
            let img = image::load_from_memory(&capture("").unwrap()).unwrap().to_rgb8();
            assert!(img.pixels().any(|p| p.0 != [0, 0, 0]), "image noire");
            for s in liste.iter().filter(|s| !s.ecran) {
                assert!(!capture(&s.id).unwrap().is_empty());
            }
        }
    }
}
