// FS Support : tickets du client depuis son poste (lot 4 des tickets FS Solutions, 17/12/2026).
//
// Décisions de Jason (17/12/2026) :
//   - un client CONNECTÉ (FS Connect) qui a l'accès Support ouvre un ticket directement dans son entreprise ; un client
//     NON connecté peut aussi en ouvrir un : il laisse un e-mail ou un téléphone, et le ticket arrive « À trier » chez
//     FS Solutions, avec l'ID du poste ;
//   - une capture de l'écran est PROPOSÉE (case cochée) : elle est prise avant l'ouverture du formulaire, le client la voit
//     en vignette et peut la retirer ; l'ID FS Support, le nom et le système du poste sont toujours joints ;
//   - Windows et macOS seulement (Android plus tard) ;
//   - « Mes demandes » : la liste et l'état des tickets ; un clic ouvre le ticket dans le portail web (fil, réponses).
// Appels (rd.fs-solutions.fr/api/<x> → SaaS /fss/api/<x>) :
//   GET  /api/support/contexte  (jeton facultatif) · POST /api/support/tickets (JSON, capture en base64)
//   GET  /api/support/tickets   (jeton exigé)
// Le SaaS relit le jeton et les droits à chaque requête : l'appli n'affiche que ce qu'il renvoie.

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/material.dart';
import 'package:fs_ui/fs_ui.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../common.dart';
import '../common/widgets/login.dart';
import '../models/platform_model.dart';
import '../utils/http_service.dart' as http;

/// Tickets depuis le poste : Windows et macOS (décision de Jason).
bool get fsSupportTicketsAvailable => isWindows || isMacOS;

Future<Uri> _fsUri(String chemin, [Map<String, String>? params]) async {
  final base = Uri.parse('${await bind.mainGetApiServer()}/api/$chemin');
  return params == null || params.isEmpty ? base : base.replace(queryParameters: params);
}

/// Jeton d'appareil seulement si un compte est connecté (sinon, requête anonyme).
Map<String, String> _fsEntetes({bool avecJeton = true}) => {
      if (avecJeton && gFFI.userModel.isLogin) ...getHttpHeaders(),
      'Content-Type': 'application/json',
    };

Map<String, dynamic> _fsCorps(dynamic resp) {
  try {
    final d = jsonDecode(decode_http_response(resp));
    if (d is Map<String, dynamic>) return d;
  } catch (_) {}
  return {};
}

String _fsSysteme() {
  try {
    return '${isWindows ? 'Windows' : isMacOS ? 'macOS' : Platform.operatingSystem} ${Platform.operatingSystemVersion}'.trim();
  } catch (_) {
    return '';
  }
}

String _fsNomPoste() {
  try {
    return Platform.localHostname;
  } catch (_) {
    return '';
  }
}

/// Carte du rail : « Un problème sur ce poste ? » + « Nouveau ticket ». Masquée sans serveur d'API.
class FsSupportTicketCard extends StatelessWidget {
  const FsSupportTicketCard({super.key});

  @override
  Widget build(BuildContext context) {
    if (!fsSupportTicketsAvailable) return const SizedBox.shrink();
    final t = FsTokens.of(context);
    return FutureBuilder<String>(
      future: bind.mainGetApiServer(),
      builder: (context, snap) {
        if ((snap.data ?? '').trim().isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: t.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FsText(FsStrings.supportCardTitle, style: FsType.sans(13, FontWeight.w700, color: t.ink)),
            const SizedBox(height: 4),
            FsText(FsStrings.supportCardText, style: FsType.sans(12, FontWeight.w400, color: t.muted)),
            const SizedBox(height: 10),
            FsButton(
              label: FsStrings.supportNew,
              height: 36,
              fontSize: 12.5,
              iconSize: 16,
              hPadding: 10,
              expand: true,
              leading: Icons.support_agent_rounded,
              onPressed: () => fsSupportNewTicketDialog(),
            ),
          ]),
        );
      },
    );
  }
}

/// Formulaire « Nouveau ticket ». La capture est prise AVANT l'ouverture (le formulaire n'y figure pas), en même temps
/// que le contexte (connecté ou non, entreprises). [onSent] est appelé après un envoi réussi (rafraîchir la liste).
Future<void> fsSupportNewTicketDialog({VoidCallback? onSent}) async {
  final attente = BotToast.showLoading();
  String captureB64 = '';
  Uint8List? capture;
  var connecte = false;
  var jetonValide = true;
  List<Map<String, dynamic>> entreprises = [];
  try {
    final resultats = await Future.wait([
      bind.mainFsCaptureScreen().catchError((_) => ''),
      () async {
        try {
          return await http.get(await _fsUri('support/contexte'), headers: _fsEntetes());
        } catch (_) {
          return null;
        }
      }(),
    ]);
    captureB64 = (resultats[0] as String?) ?? '';
    if (captureB64.isNotEmpty) {
      try {
        capture = base64Decode(captureB64);
      } catch (_) {
        captureB64 = '';
      }
    }
    final resp = resultats[1];
    if (resp != null) {
      final code = (resp as dynamic).statusCode as int;
      final corps = _fsCorps(resp);
      // Jeton refusé (session expirée) : le ticket part en anonyme, et on le dit.
      if (code == 401) jetonValide = false;
      connecte = code == 200 && corps['connecte'] == true;
      entreprises = (corps['entreprises'] as List? ?? []).whereType<Map<String, dynamic>>().toList();
    }
  } finally {
    attente();
  }

  final titre = TextEditingController();
  final description = TextEditingController();
  final nom = TextEditingController();
  final email = TextEditingController();
  final telephone = TextEditingController();
  int? entreprise = entreprises.length == 1 ? entreprises.first['id'] as int? : null;
  var joindre = capture != null;
  var envoi = false;
  String? erreur;
  String? reference;
  String? lien;
  // Connecté sans entreprise Support : le ticket arrive « À trier », relié au compte ; pas besoin de coordonnées.
  final anonyme = !connecte;

  gFFI.dialogManager.show((setState, close, context) {
    Future<void> envoyer() async {
      if (envoi) return;
      if (reference != null) {
        close();
        return;
      }
      String? manque;
      if (titre.text.trim().length < 3) {
        manque = FsStrings.supportTitleMissing;
      } else if (description.text.trim().length < 10) {
        manque = FsStrings.supportDescriptionMissing;
      } else if (connecte && entreprises.length > 1 && entreprise == null) {
        manque = FsStrings.supportCompanyMissing;
      } else if (anonyme && email.text.trim().isEmpty && telephone.text.trim().isEmpty) {
        manque = FsStrings.supportContactMissing;
      }
      if (manque != null) {
        setState(() => erreur = manque);
        return;
      }
      setState(() {
        envoi = true;
        erreur = null;
      });
      try {
        final corps = jsonEncode({
          'id': await bind.mainGetMyId(),
          'uuid': await bind.mainGetUuid(),
          'version': await bind.mainGetVersion(),
          'os': _fsSysteme(),
          'hostname': _fsNomPoste(),
          'titre': titre.text.trim(),
          'description': description.text.trim(),
          if (entreprise != null) 'entrepriseId': entreprise,
          if (anonyme) 'nom': nom.text.trim(),
          if (anonyme) 'email': email.text.trim(),
          if (anonyme) 'telephone': telephone.text.trim(),
          if (joindre && captureB64.isNotEmpty) 'capture': {'nom': 'capture.jpg', 'base64': captureB64},
        });
        final resp = await http.post(await _fsUri('support/tickets'), headers: _fsEntetes(avecJeton: jetonValide), body: corps);
        final d = _fsCorps(resp);
        if (resp.statusCode == 201 && d['ok'] == true) {
          setState(() {
            reference = '${d['reference'] ?? ''} — ${d['message'] ?? ''}';
            lien = (d['url'] ?? '').toString().isEmpty ? null : d['url'].toString();
          });
          onSent?.call();
        } else if (resp.statusCode == 401) {
          setState(() => erreur = 'Session FS Support expirée : reconnectez-vous avec FS Connect, puis renvoyez le ticket.');
        } else {
          setState(() => erreur = (d['error'] ?? 'Envoi impossible (HTTP ${resp.statusCode}) : réessayez ou appelez FS Solutions.').toString());
        }
      } catch (_) {
        setState(() => erreur = 'Envoi impossible : vérifiez la connexion Internet, ou appelez FS Solutions.');
      } finally {
        setState(() => envoi = false);
      }
    }

    InputDecoration champ(String libelle, {String? aide}) => InputDecoration(labelText: libelle, hintText: aide, counterText: '');
    final discret = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);

    final contenu = reference != null
        ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(FsStrings.supportSent, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(reference!),
          ])
        : SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!jetonValide) Text('Session FS Support expirée : le ticket partira sans votre compte.', style: discret).marginOnly(bottom: 8),
              if (connecte && entreprises.length > 1)
                DropdownButtonFormField<int>(
                  value: entreprise,
                  decoration: champ(FsStrings.supportCompany),
                  items: [
                    for (final e in entreprises)
                      DropdownMenuItem<int>(value: e['id'] as int?, child: Text((e['nom'] ?? '').toString(), overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: envoi ? null : (v) => setState(() => entreprise = v),
                ),
              TextField(controller: titre, autofocus: true, maxLength: 180, decoration: champ(FsStrings.supportTitle, aide: FsStrings.supportTitleHint)),
              TextField(
                controller: description,
                minLines: 3,
                maxLines: 6,
                maxLength: 4000,
                decoration: champ(FsStrings.supportDescription, aide: FsStrings.supportDescriptionHint),
              ),
              if (anonyme) ...[
                const SizedBox(height: 4),
                Text(FsStrings.supportContact, style: discret),
                TextField(controller: nom, maxLength: 120, decoration: champ(FsStrings.supportName)),
                Row(children: [
                  Expanded(child: TextField(controller: email, maxLength: 254, keyboardType: TextInputType.emailAddress, decoration: champ(FsStrings.supportEmail))),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(controller: telephone, maxLength: 30, keyboardType: TextInputType.phone, decoration: champ(FsStrings.supportPhone))),
                ]),
              ],
              const SizedBox(height: 8),
              if (capture != null) ...[
                CheckboxListTile(
                  value: joindre,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(FsStrings.supportCapture),
                  onChanged: envoi ? null : (v) => setState(() => joindre = v ?? false),
                ),
                AnimatedOpacity(
                  opacity: joindre ? 1 : 0.35,
                  duration: const Duration(milliseconds: 150),
                  child: Container(
                    height: 150,
                    alignment: Alignment.centerLeft,
                    child: Image.memory(capture!, fit: BoxFit.contain, gaplessPlayback: true),
                  ),
                ),
              ] else
                Text(FsStrings.supportCaptureNone, style: discret),
              const SizedBox(height: 8),
              Text(FsStrings.supportNote, style: discret),
              if (erreur != null) ...[
                const SizedBox(height: 8),
                Text(erreur!, style: const TextStyle(color: Colors.red)),
              ],
              if (envoi) const LinearProgressIndicator().marginOnly(top: 8),
            ]),
          );

    return CustomAlertDialog(
      title: Row(children: [
        Icon(Icons.support_agent_rounded, color: MyTheme.accent),
        const SizedBox(width: 10),
        const Text(FsStrings.supportDialog),
      ]),
      content: SizedBox(width: 500, child: contenu),
      actions: reference != null
          ? [
              if (lien != null)
                dialogButton(FsStrings.supportOpen, icon: const Icon(Icons.open_in_new_rounded), isOutline: true, onPressed: () => launchUrl(Uri.parse(lien!))),
              dialogButton('Close', icon: const Icon(Icons.done_rounded), onPressed: close),
            ]
          : [
              dialogButton('Cancel', icon: const Icon(Icons.close_rounded), onPressed: close, isOutline: true),
              dialogButton(FsStrings.supportSend, icon: const Icon(Icons.send_rounded), onPressed: envoi ? null : envoyer),
            ],
      onSubmit: reference != null ? close : null,
      onCancel: close,
    );
  });
}

/// Panneau « Mes demandes » : tickets du compte connecté, état, et lien vers le portail.
class FsSupportDemandesPage extends StatefulWidget {
  const FsSupportDemandesPage({super.key});

  @override
  State<FsSupportDemandesPage> createState() => _FsSupportDemandesPageState();
}

class _FsSupportDemandesPageState extends State<FsSupportDemandesPage> {
  bool _chargement = false;
  String _erreur = '';
  List<Map<String, dynamic>> _tickets = [];

  @override
  void initState() {
    super.initState();
    if (gFFI.userModel.isLogin) _charger();
  }

  Future<void> _charger() async {
    if (!gFFI.userModel.isLogin) return;
    setState(() {
      _chargement = true;
      _erreur = '';
    });
    try {
      final resp = await http.get(await _fsUri('support/tickets'), headers: _fsEntetes());
      final corps = _fsCorps(resp);
      if (resp.statusCode == 401) throw 'Session FS Support expirée : reconnectez-vous avec FS Connect.';
      if (resp.statusCode != 200) throw (corps['error'] ?? 'Chargement impossible (HTTP ${resp.statusCode}).').toString();
      if (!mounted) return;
      setState(() => _tickets = (corps['tickets'] as List? ?? []).whereType<Map<String, dynamic>>().toList());
    } catch (e) {
      if (mounted) setState(() => _erreur = e.toString());
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  String _date(dynamic valeur) {
    final d = DateTime.tryParse((valeur ?? '').toString());
    if (d == null) return '';
    final l = d.toLocal();
    String deux(int n) => n.toString().padLeft(2, '0');
    return '${deux(l.day)}/${deux(l.month)}/${l.year} ${deux(l.hour)}:${deux(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = FsTokens.of(context);
    return Obx(() {
      final connecte = gFFI.userModel.isLogin;
      final outils = [
        FsButton(label: FsStrings.supportNew, leading: Icons.add_rounded, height: 36, fontSize: 13, iconSize: 17, hPadding: 12, onPressed: () => fsSupportNewTicketDialog(onSent: _charger)),
        if (connecte) ...[
          const SizedBox(width: 8),
          FsButton(
            label: FsStrings.supportRefresh,
            leading: Icons.refresh_rounded,
            kind: FsButtonKind.ghost,
            height: 36,
            fontSize: 13,
            iconSize: 17,
            hPadding: 12,
            onPressed: _chargement ? null : _charger,
          ),
        ],
      ];
      if (!connecte) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const FsPanelHead(title: FsStrings.supportNav),
          FsEmptyState(
            title: FsStrings.supportLoginTitle,
            text: FsStrings.supportLoginText,
            action: Row(children: [
              FsButton(label: FsStrings.connect, trailing: Icons.login_rounded, onPressed: () async {
                await loginDialog();
                _charger();
              }),
              const SizedBox(width: 8),
              FsButton(label: FsStrings.supportNew, leading: Icons.support_agent_rounded, kind: FsButtonKind.ghost, onPressed: () => fsSupportNewTicketDialog()),
            ]),
          ),
        ]);
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FsPanelHead(title: FsStrings.supportNav, sub: FsStrings.supportListSub, tools: outils),
        if (_chargement) const LinearProgressIndicator(minHeight: 2),
        if (_erreur.isNotEmpty) FsText(_erreur, style: FsType.sans(13, FontWeight.w500, color: Colors.red)).marginOnly(top: 8),
        if (!_chargement && _erreur.isEmpty && _tickets.isEmpty)
          const FsEmptyState(title: FsStrings.supportListEmpty, text: FsStrings.supportListEmptyText)
        else
          Expanded(
            child: ListView.separated(
              itemCount: _tickets.length,
              separatorBuilder: (_, __) => Divider(height: 1, color: t.line),
              itemBuilder: (context, i) {
                final ticket = _tickets[i];
                final url = (ticket['url'] ?? '').toString();
                final attente = ticket['attenteClient'] == true;
                return InkWell(
                  onTap: url.isEmpty ? null : () => launchUrl(Uri.parse(url)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          FsText('${ticket['titre'] ?? ''}', style: FsType.sans(13.5, FontWeight.w600, color: t.ink)),
                          const SizedBox(height: 2),
                          FsText(
                            [ticket['reference'], ticket['entreprise'], _date(ticket['maj_le'])].where((x) => (x ?? '').toString().isNotEmpty).join(' · '),
                            style: FsType.sans(12, FontWeight.w400, color: t.muted),
                          ),
                        ]),
                      ),
                      const SizedBox(width: 12),
                      FsText(
                        '${ticket['statutLibelle'] ?? ticket['statut'] ?? ''}',
                        style: FsType.sans(12, FontWeight.w700, color: attente ? t.acc : t.muted),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.open_in_new_rounded, size: 16, color: t.muted),
                    ]),
                  ),
                );
              },
            ),
          ),
      ]);
    });
  }
}
