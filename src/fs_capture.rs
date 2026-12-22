// FS Support : captures jointes à un ticket (écran ou fenêtre). Lot 4 des tickets, 17/12/2026 ; repris le 22/12/2026.
//
// Décision de Jason : la capture est PROPOSÉE. Le client la voit en vignette avant l'envoi et peut la retirer ou en
// choisir une autre (un écran, une fenêtre) : rien ne part sans qu'il ait cliqué sur « Envoyer ». Windows et macOS
// seulement ; en cas d'échec (droit « Enregistrement de l'écran » absent sur macOS, session verrouillée…), une chaîne
// vide : le ticket part sans capture.
//
// 22/12/2026 : la première version passait par `scrap::Display::primary()`, jamais écrite sous Windows (elle renvoie
// toujours NotFound) : aucune capture n'était possible sur un PC. Le moteur (`fs_capture/moteur.rs`) appelle maintenant
// directement le système. Il ne dépend pas du reste de l'appli : la CI le teste seul (fs-capture-check.yml).

#[cfg(any(target_os = "windows", target_os = "macos"))]
mod moteur;

#[cfg(any(target_os = "windows", target_os = "macos"))]
fn autorisee() -> bool {
    // Sans ce droit, macOS rend une image du bureau sans aucune fenêtre : mieux vaut ne rien joindre.
    #[cfg(target_os = "macos")]
    return crate::platform::is_can_screen_recording(false);
    #[cfg(not(target_os = "macos"))]
    true
}

/// Écrans et fenêtres que l'on peut joindre : `[{id, type, nom, largeur, hauteur, vignette}]` (vignette : JPEG base64).
pub fn sources_json() -> String {
    #[cfg(any(target_os = "windows", target_os = "macos"))]
    if autorisee() {
        let liste: Vec<serde_json::Value> = moteur::sources()
            .into_iter()
            .map(|s| {
                serde_json::json!({
                    "id": s.id,
                    "type": if s.ecran { "ecran" } else { "fenetre" },
                    "nom": s.nom,
                    "largeur": s.largeur,
                    "hauteur": s.hauteur,
                    "vignette": crate::common::encode64(s.vignette),
                })
            })
            .collect();
        return serde_json::Value::Array(liste).to_string();
    }
    "[]".to_owned()
}

/// Capture d'une source (`id` rendu par [`sources_json`], ou vide pour l'écran principal) : JPEG base64, vide si échec.
pub fn capture_base64(id: &str) -> String {
    #[cfg(any(target_os = "windows", target_os = "macos"))]
    {
        if !autorisee() {
            hbb_common::log::warn!("FS Support : capture impossible, droit d'enregistrement de l'écran absent");
            return String::new();
        }
        match moteur::capture(id) {
            Ok(jpeg) => return crate::common::encode64(jpeg),
            Err(e) => hbb_common::log::warn!("FS Support : capture pour le ticket impossible : {}", e),
        }
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    let _ = id;
    String::new()
}
