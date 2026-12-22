// Formulaire « Nouveau ticket » (lot 4 des tickets ; refait le 22/12/2026 sur demande de Jason) : libellés au-dessus des
// champs et vrais espaces, entreprise que l'on cherche en tapant, capture au choix (un écran ou une fenêtre).
// Widgets purs : les données et les captures arrivent par des rappels ; le client les branche dans `fs_support_tickets.dart`.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../strings.dart';
import '../tokens.dart';
import '../typography.dart';
import 'primitives.dart';

class FsTicketCompany {
  const FsTicketCompany(this.id, this.name);
  final int id;
  final String name;
}

class FsCaptureSource {
  const FsCaptureSource({required this.id, required this.screen, required this.name, required this.thumbnail});
  final String id;

  /// Un écran entier ; sinon, une fenêtre.
  final bool screen;
  final String name;
  final Uint8List thumbnail;
}

/// Saisie du ticket, gardée par l'appelant : elle survit aux reconstructions de la fenêtre.
class FsTicketDraft {
  final title = TextEditingController();
  final description = TextEditingController();
  final name = TextEditingController();
  final email = TextEditingController();
  final phone = TextEditingController();
  int? companyId;

  /// Capture jointe (JPEG) ; `null` : le ticket part sans.
  Uint8List? capture;

  void dispose() {
    for (final c in [title, description, name, email, phone]) {
      c.dispose();
    }
  }
}

/// Minuscules sans accents, pour chercher « ecole » et trouver « École ».
String fsSearchKey(String s) {
  const accents = {
    'à': 'a', 'â': 'a', 'ä': 'a', 'á': 'a', 'ç': 'c', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'î': 'i', 'ï': 'i', //
    'í': 'i', 'ô': 'o', 'ö': 'o', 'ó': 'o', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ú': 'u', 'ÿ': 'y', 'ñ': 'n', 'œ': 'oe', 'æ': 'ae', '’': "'",
  };
  return s.trim().toLowerCase().split('').map((c) => accents[c] ?? c).join();
}

// L'exemple est plus léger que la saisie : en gras, il passait pour un champ déjà rempli.
TextStyle _styleSaisie(FsTokens t) => FsType.sans(14, FontWeight.w500, color: t.ink);
TextStyle _styleAide(FsTokens t) => FsType.sans(14, FontWeight.w400, color: t.muted);

/// Libellé au-dessus d'un champ.
class FsLabeled extends StatelessWidget {
  const FsLabeled({super.key, required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        FsText(label, style: FsType.sans(13, FontWeight.w600, color: FsTokens.of(context).ink)),
        const SizedBox(height: 6),
        child,
      ]);
}

/// Choix de l'entreprise : on tape pour filtrer, ou on ouvre la liste. Entrée prend la première proposition.
class FsCompanyField extends StatefulWidget {
  const FsCompanyField({super.key, required this.companies, required this.value, required this.onChanged, this.enabled = true});
  final List<FsTicketCompany> companies;
  final int? value;
  final ValueChanged<int?> onChanged;
  final bool enabled;

  @override
  State<FsCompanyField> createState() => _FsCompanyFieldState();
}

class _FsCompanyFieldState extends State<FsCompanyField> {
  final _texte = TextEditingController();
  final _focus = FocusNode();
  bool _ouvert = false;

  /// Vrai après une frappe : la liste est filtrée. Faux à l'ouverture : tout est proposé, même une fois le choix fait.
  bool _filtre = false;

  @override
  void initState() {
    super.initState();
    for (final c in widget.companies) {
      if (c.id == widget.value) _texte.text = c.name;
    }
    _focus.addListener(() {
      if (!_focus.hasFocus && mounted) setState(() => _ouvert = false);
    });
  }

  @override
  void dispose() {
    _texte.dispose();
    _focus.dispose();
    super.dispose();
  }

  List<FsTicketCompany> get _propositions {
    final cle = fsSearchKey(_texte.text);
    if (!_filtre || cle.isEmpty) return widget.companies;
    final trouvees = widget.companies.where((c) => fsSearchKey(c.name).contains(cle)).toList();
    // Les noms qui commencent par la saisie passent devant.
    return [
      ...trouvees.where((c) => fsSearchKey(c.name).startsWith(cle)),
      ...trouvees.where((c) => !fsSearchKey(c.name).startsWith(cle)),
    ];
  }

  void _ouvrir() => setState(() {
        _ouvert = true;
        _filtre = false;
      });

  void _choisir(FsTicketCompany c) {
    _texte.value = TextEditingValue(text: c.name, selection: TextSelection.collapsed(offset: c.name.length));
    setState(() => _ouvert = false);
    widget.onChanged(c.id);
  }

  void _saisie(String texte) {
    setState(() {
      _ouvert = true;
      _filtre = true;
    });
    // Un nom tapé en entier vaut un choix ; sinon, le choix précédent ne correspond plus au texte.
    final cle = fsSearchKey(texte);
    final exactes = widget.companies.where((c) => fsSearchKey(c.name) == cle).toList();
    widget.onChanged(exactes.length == 1 ? exactes.first.id : null);
  }

  @override
  Widget build(BuildContext context) {
    final t = FsTokens.of(context);
    final propositions = _propositions;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      TextField(
        controller: _texte,
        focusNode: _focus,
        enabled: widget.enabled,
        style: _styleSaisie(t),
        onTap: _ouvrir,
        onChanged: _saisie,
        onEditingComplete: () {
          if (_ouvert && propositions.isNotEmpty) _choisir(propositions.first);
        },
        decoration: InputDecoration(
          hintText: FsStrings.supportCompanyHint,
          hintStyle: _styleAide(t),
          suffixIcon: TextFieldTapRegion(
            child: IconButton(
              tooltip: FsStrings.supportCompanyList,
              icon: Icon(_ouvert ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
              onPressed: !widget.enabled
                  ? null
                  : () {
                      if (_ouvert) {
                        setState(() => _ouvert = false);
                      } else {
                        _focus.requestFocus();
                        _ouvrir();
                      }
                    },
            ),
          ),
        ),
      ),
      if (_ouvert)
        // Même zone que le champ : cliquer une proposition ne lui fait pas perdre le focus avant le clic.
        TextFieldTapRegion(
          child: Container(
            constraints: const BoxConstraints(maxHeight: 188),
            decoration: BoxDecoration(
              color: t.field,
              border: Border(left: BorderSide(color: t.line), right: BorderSide(color: t.line), bottom: BorderSide(color: t.line)),
            ),
            child: propositions.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: FsText(FsStrings.supportCompanyNone, style: FsType.sans(13, FontWeight.w400, color: t.muted)),
                  )
                : SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final c in propositions)
                        FsHover(
                          onTap: () => _choisir(c),
                          builder: (context, survol, _) => Container(
                            color: survol ? t.hov : (c.id == widget.value ? t.sel : null),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            child: FsText(c.name,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: FsType.sans(13.5, FontWeight.w500, color: t.ink)),
                          ),
                        ),
                    ]),
                  ),
          ),
        ),
    ]);
  }
}

/// Capture jointe au ticket : vignette, retrait, et choix d'un écran ou d'une fenêtre.
class FsCaptureField extends StatefulWidget {
  const FsCaptureField({
    super.key,
    required this.capture,
    required this.onChanged,
    required this.loadSources,
    required this.takeCapture,
    this.enabled = true,
  });

  final Uint8List? capture;
  final ValueChanged<Uint8List?> onChanged;
  final Future<List<FsCaptureSource>> Function() loadSources;
  final Future<Uint8List?> Function(FsCaptureSource source) takeCapture;
  final bool enabled;

  @override
  State<FsCaptureField> createState() => _FsCaptureFieldState();
}

class _FsCaptureFieldState extends State<FsCaptureField> {
  /// `null` : le choix est fermé. Sinon, `true` pour les écrans, `false` pour les fenêtres.
  bool? _choixEcran;
  List<FsCaptureSource> _sources = [];
  bool _occupe = false;
  String? _message;

  Future<void> _ouvrir(bool ecran) async {
    if (_occupe) return;
    setState(() {
      _occupe = true;
      _message = null;
      _choixEcran = null;
    });
    List<FsCaptureSource> sources = [];
    try {
      sources = (await widget.loadSources()).where((s) => s.screen == ecran).toList();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _occupe = false;
      _sources = sources;
      if (sources.isEmpty) {
        _message = ecran ? FsStrings.supportCaptureNoScreen : FsStrings.supportCaptureNoWindow;
      } else {
        _choixEcran = ecran;
      }
    });
    // Un seul écran : rien à choisir.
    if (ecran && sources.length == 1) await _prendre(sources.first);
  }

  Future<void> _prendre(FsCaptureSource source) async {
    if (_occupe) return;
    setState(() {
      _occupe = true;
      _message = null;
    });
    Uint8List? image;
    try {
      image = await widget.takeCapture(source);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _occupe = false;
      if (image == null) {
        _message = FsStrings.supportCaptureFailed;
      } else {
        _choixEcran = null;
      }
    });
    if (image != null) widget.onChanged(image);
  }

  Widget _vignette(FsCaptureSource s, bool actif) => _Vignette(source: s, onTap: actif ? () => _prendre(s) : null);

  @override
  Widget build(BuildContext context) {
    final t = FsTokens.of(context);
    final actif = widget.enabled && !_occupe;
    final discret = FsType.sans(12.5, FontWeight.w400, color: t.muted);
    Widget bouton(String libelle, IconData icone, VoidCallback action) => FsButton(
        label: libelle, leading: icone, kind: FsButtonKind.ghost, height: 36, fontSize: 13, iconSize: 17, hPadding: 12, onPressed: actif ? action : null);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (widget.capture != null)
        Container(
          height: 150,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: t.bg2, border: Border.all(color: t.line)),
          child: Stack(children: [
            Positioned.fill(child: Image.memory(widget.capture!, fit: BoxFit.contain, gaplessPlayback: true)),
            Positioned(
              top: 0,
              right: 0,
              child: Container(
                color: t.bg,
                child: FsIconButton(
                  icon: Icons.close_rounded,
                  tooltip: FsStrings.supportCaptureRemove,
                  onPressed: actif ? () => widget.onChanged(null) : null,
                ),
              ),
            ),
          ]),
        )
      else
        FsText(FsStrings.supportCaptureEmpty, style: discret),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 10, children: [
        bouton(FsStrings.supportCaptureScreen, Icons.desktop_windows_outlined, () => _ouvrir(true)),
        bouton(FsStrings.supportCaptureWindow, Icons.web_asset_rounded, () => _ouvrir(false)),
      ]),
      if (_occupe) ...[const SizedBox(height: 10), const LinearProgressIndicator(minHeight: 2)],
      if (_message != null) ...[
        const SizedBox(height: 10),
        FsText(_message!, softWrap: true, style: FsType.sans(12.5, FontWeight.w500, color: t.danger)),
      ],
      if (_choixEcran != null) ...[
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(color: t.bg2, border: Border.all(color: t.line)),
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(
                child: FsText(_choixEcran! ? FsStrings.supportCapturePickScreen : FsStrings.supportCapturePickWindow,
                    softWrap: true, style: FsType.sans(13, FontWeight.w600, color: t.ink)),
              ),
              FsIconButton(icon: Icons.close_rounded, tooltip: FsStrings.supportCaptureClose, onPressed: () => setState(() => _choixEcran = null)),
            ]),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 290),
              child: SingleChildScrollView(
                // Pas de LayoutBuilder : interdit dans une AlertDialog, qui mesure les largeurs intrinsèques.
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 0; i < _sources.length; i += 2) ...[
                    if (i > 0) const SizedBox(height: 12),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: _vignette(_sources[i], actif)),
                      const SizedBox(width: 12),
                      Expanded(child: i + 1 < _sources.length ? _vignette(_sources[i + 1], actif) : const SizedBox()),
                    ]),
                  ],
                ]),
              ),
            ),
          ]),
        ),
      ],
    ]);
  }
}

class _Vignette extends StatelessWidget {
  const _Vignette({required this.source, this.onTap});
  final FsCaptureSource source;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = FsTokens.of(context);
    return Semantics(
      button: true,
      label: source.name,
      child: FsHover(
        onTap: onTap,
        builder: (context, survol, _) => Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: survol ? t.hov : t.bg, border: Border.all(color: survol ? t.acc : t.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            SizedBox(height: 96, child: Image.memory(source.thumbnail, fit: BoxFit.contain, gaplessPlayback: true)),
            const SizedBox(height: 6),
            FsText(source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: FsType.sans(12, FontWeight.w500, color: t.ink)),
          ]),
        ),
      ),
    );
  }
}

/// Corps de la fenêtre « Nouveau ticket » (sans titre ni boutons d'action).
class FsTicketForm extends StatefulWidget {
  const FsTicketForm({
    super.key,
    required this.draft,
    required this.companies,
    required this.anonymous,
    required this.loadSources,
    required this.takeCapture,
    this.notice,
    this.error,
    this.sending = false,
  });

  final FsTicketDraft draft;
  final List<FsTicketCompany> companies;

  /// Non connecté : on demande de quoi répondre.
  final bool anonymous;
  final Future<List<FsCaptureSource>> Function() loadSources;
  final Future<Uint8List?> Function(FsCaptureSource source) takeCapture;
  final String? notice;
  final String? error;
  final bool sending;

  @override
  State<FsTicketForm> createState() => _FsTicketFormState();
}

class _FsTicketFormState extends State<FsTicketForm> {
  static const _espace = SizedBox(height: 18);

  @override
  Widget build(BuildContext context) {
    final t = FsTokens.of(context);
    final d = widget.draft;
    final discret = FsType.sans(12.5, FontWeight.w400, color: t.muted);
    Widget champ(String libelle, TextEditingController c, int max, {String? aide, bool autofocus = false, int lignes = 1, TextInputType? clavier}) =>
        FsLabeled(
          label: libelle,
          child: TextField(
            controller: c,
            autofocus: autofocus,
            enabled: !widget.sending,
            minLines: lignes,
            maxLines: lignes == 1 ? 1 : lignes + 4,
            keyboardType: clavier,
            inputFormatters: [LengthLimitingTextInputFormatter(max)],
            style: _styleSaisie(t),
            decoration: InputDecoration(hintText: aide, hintStyle: _styleAide(t)),
          ),
        );

    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.notice != null) ...[FsText(widget.notice!, softWrap: true, style: discret), _espace],
      if (widget.companies.length > 1) ...[
        FsLabeled(
          label: FsStrings.supportCompany,
          child: FsCompanyField(
            companies: widget.companies,
            value: d.companyId,
            enabled: !widget.sending,
            onChanged: (id) => setState(() => d.companyId = id),
          ),
        ),
        _espace,
      ],
      champ(FsStrings.supportTitle, d.title, 180, aide: FsStrings.supportTitleHint, autofocus: true),
      _espace,
      champ(FsStrings.supportDescription, d.description, 4000, aide: FsStrings.supportDescriptionHint, lignes: 4),
      if (widget.anonymous) ...[
        _espace,
        FsText(FsStrings.supportContact, softWrap: true, style: discret),
        const SizedBox(height: 12),
        champ(FsStrings.supportName, d.name, 120),
        _espace,
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: champ(FsStrings.supportEmail, d.email, 254, clavier: TextInputType.emailAddress)),
          const SizedBox(width: 16),
          Expanded(child: champ(FsStrings.supportPhone, d.phone, 30, clavier: TextInputType.phone)),
        ]),
      ],
      _espace,
      FsLabeled(
        label: FsStrings.supportCapture,
        child: FsCaptureField(
          capture: d.capture,
          enabled: !widget.sending,
          loadSources: widget.loadSources,
          takeCapture: widget.takeCapture,
          onChanged: (image) => setState(() => d.capture = image),
        ),
      ),
      _espace,
      FsText(FsStrings.supportNote, softWrap: true, style: discret),
      if (widget.error != null) ...[
        const SizedBox(height: 12),
        FsText(widget.error!, softWrap: true, style: FsType.sans(13, FontWeight.w600, color: t.danger)),
      ],
      if (widget.sending) ...[const SizedBox(height: 12), const LinearProgressIndicator(minHeight: 2)],
    ]);
  }
}
