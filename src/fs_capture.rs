// FS Support : capture de l'écran principal du poste, jointe à un ticket (lot 4 des tickets, 17/12/2026).
//
// Décision de Jason : la capture est PROPOSÉE (case cochée). Le client la voit en vignette avant l'envoi et peut la
// retirer : rien ne part sans qu'il ait cliqué sur « Envoyer ». La capture est prise par l'interface, sur l'écran
// principal, réduite à 1600 px de large au plus et compressée en JPEG (quelques centaines de Ko), puis rendue en
// base64 à Flutter. Windows et macOS seulement (décision de Jason) ; ailleurs, ou en cas d'échec (droit
// « Enregistrement de l'écran » absent sur macOS, session verrouillée…), une chaîne vide : le ticket part sans capture.

#[cfg(any(target_os = "windows", target_os = "macos"))]
mod imp {
    use hbb_common::{bail, ResultType};
    use scrap::{Capturer, Display, Frame, Pixfmt, TraitCapturer, TraitPixelBuffer};
    use std::io::ErrorKind::WouldBlock;
    use std::time::{Duration, Instant};

    const LARGEUR_MAX: u32 = 1600;
    const QUALITE_JPEG: u8 = 80;
    const DELAI_MAX: Duration = Duration::from_secs(3);

    pub fn capture_ecran_jpeg() -> ResultType<Vec<u8>> {
        let display = Display::primary()?;
        let mut capturer = Capturer::new(display)?;
        let debut = Instant::now();
        loop {
            match capturer.frame(Duration::from_millis(100)) {
                Ok(Frame::PixelBuffer(f)) => return encoder(f.data(), f.width(), f.height(), f.stride(), f.pixfmt()),
                Ok(_) => bail!("capture : image non lisible (texture)"),
                Err(e) if e.kind() == WouldBlock => {
                    if debut.elapsed() > DELAI_MAX {
                        bail!("capture : aucune image en {:?}", DELAI_MAX);
                    }
                    std::thread::sleep(Duration::from_millis(50));
                }
                Err(e) => return Err(e.into()),
            }
        }
    }

    fn encoder(data: &[u8], w: usize, h: usize, stride: Vec<usize>, pixfmt: Pixfmt) -> ResultType<Vec<u8>> {
        if w == 0 || h == 0 {
            bail!("capture : écran vide");
        }
        let (r, b) = match pixfmt {
            Pixfmt::BGRA => (2, 0),
            Pixfmt::RGBA => (0, 2),
            _ => bail!("capture : format de pixels non géré"),
        };
        let pas = stride.first().copied().filter(|s| *s >= w * 4).unwrap_or(data.len() / h);
        if pas < w * 4 || data.len() < pas * (h - 1) + w * 4 {
            bail!("capture : tampon incomplet");
        }
        let mut rgb = image::RgbImage::new(w as u32, h as u32);
        for y in 0..h {
            let ligne = &data[y * pas..y * pas + w * 4];
            for x in 0..w {
                let p = &ligne[x * 4..x * 4 + 4];
                rgb.put_pixel(x as u32, y as u32, image::Rgb([p[r], p[1], p[b]]));
            }
        }
        let image = if rgb.width() > LARGEUR_MAX {
            let hauteur = ((rgb.height() as u64 * LARGEUR_MAX as u64) / rgb.width() as u64).max(1) as u32;
            image::imageops::resize(&rgb, LARGEUR_MAX, hauteur, image::imageops::FilterType::Triangle)
        } else {
            rgb
        };
        let mut sortie = Vec::new();
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut sortie, QUALITE_JPEG).encode_image(&image)?;
        Ok(sortie)
    }
}

/// Capture de l'écran principal en JPEG, encodée en base64 ; chaîne vide si indisponible.
pub fn capture_ecran_base64() -> String {
    #[cfg(any(target_os = "windows", target_os = "macos"))]
    {
        match imp::capture_ecran_jpeg() {
            Ok(jpeg) => return crate::common::encode64(jpeg),
            Err(e) => hbb_common::log::warn!("FS Support : capture pour le ticket impossible : {}", e),
        }
    }
    String::new()
}
