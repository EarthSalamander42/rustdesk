// Fenêtre « Nouveau ticket » (22/12/2026) : espaces, entreprise que l'on tape, capture d'un écran ou d'une fenêtre.
// Planches « captures » : voir fs_connect_button_test.dart.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fs_ui/fs_ui.dart';

const _entreprises = [
  FsTicketCompany(1, 'Atelier Durand'),
  FsTicketCompany(2, 'Boulangerie du Port'),
  FsTicketCompany(3, 'École Sainte-Anne'),
  FsTicketCompany(4, 'Garage de l’École'),
];

/// Fausse capture : un bureau avec une fenêtre.
Future<Uint8List> _image(Color fond, [double l = 320, double h = 180]) async {
  final r = ui.PictureRecorder();
  Canvas(r)
    ..drawRect(Rect.fromLTWH(0, 0, l, h), Paint()..color = fond)
    ..drawRect(Rect.fromLTWH(l * .2, h * .2, l * .6, h * .6), Paint()..color = Colors.white)
    ..drawRect(Rect.fromLTWH(l * .2, h * .2, l * .6, h * .1), Paint()..color = Colors.black54);
  final img = await r.endRecording().toImage(l.toInt(), h.toInt());
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

/// Comme dans l'appli : dans une AlertDialog défilante (elle calcule des largeurs intrinsèques).
Widget _app(Widget form, {Brightness b = Brightness.light, Key? cle}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: fsAtelierTheme(null, b, FsPalette.atelier),
      home: RepaintBoundary(
        key: cle,
        child: Scaffold(
          body: AlertDialog(
            scrollable: true,
            title: const Text(FsStrings.supportDialog),
            content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: SizedBox(width: 560, child: form)),
          ),
        ),
      ),
    );

void main() {
  late Uint8List image;
  late List<FsCaptureSource> sources;

  Future<void> preparer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      image = await _image(Colors.teal);
      sources = [
        FsCaptureSource(id: 'ecran:0', screen: true, name: 'Écran principal', thumbnail: await _image(Colors.teal, 320, 90)),
        FsCaptureSource(id: 'ecran:1', screen: true, name: 'Écran 2', thumbnail: await _image(Colors.indigo)),
        FsCaptureSource(id: 'fenetre:7', screen: false, name: 'Facture mars.xlsx - Excel', thumbnail: await _image(Colors.green)),
        FsCaptureSource(id: 'fenetre:8', screen: false, name: 'Boîte de réception - Outlook avec un titre très long', thumbnail: await _image(Colors.blue)),
        FsCaptureSource(id: 'fenetre:9', screen: false, name: 'Imprimantes', thumbnail: await _image(Colors.orange, 120, 200)),
      ];
    });
  }

  FsTicketForm formulaire(FsTicketDraft d, {bool anonyme = false, List<String>? prises, bool echec = false, String? erreur}) => FsTicketForm(
        draft: d,
        companies: anonyme ? const [] : _entreprises,
        anonymous: anonyme,
        loadSources: () async => sources,
        takeCapture: (s) async {
          prises?.add(s.id);
          return echec ? null : image;
        },
        error: erreur,
      );

  final champEntreprise = find.descendant(of: find.byType(FsCompanyField), matching: find.byType(TextField));

  test('recherche sans accents ni majuscules', () {
    expect(fsSearchKey(' École d’Œuvre '), "ecole d'oeuvre");
  });

  testWidgets('les champs sont espacés de 16 px au moins', (tester) async {
    await preparer(tester);
    await tester.pumpWidget(_app(formulaire(FsTicketDraft())));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final blocs = find.byType(FsLabeled);
    expect(blocs, findsNWidgets(4));
    for (var i = 1; i < 4; i++) {
      expect(tester.getRect(blocs.at(i)).top - tester.getRect(blocs.at(i - 1)).bottom, greaterThanOrEqualTo(16));
    }
  });

  testWidgets('entreprise : on tape, la liste se filtre, un clic choisit', (tester) async {
    await preparer(tester);
    final d = FsTicketDraft();
    await tester.pumpWidget(_app(formulaire(d)));
    await tester.enterText(champEntreprise, 'ecole');
    await tester.pumpAndSettle();
    expect(find.text('Atelier Durand'), findsNothing);
    // Le nom qui commence par la saisie passe devant.
    expect(tester.getTopLeft(find.text('École Sainte-Anne')).dy, lessThan(tester.getTopLeft(find.text('Garage de l’École')).dy));
    expect(d.companyId, isNull);
    await tester.tap(find.text('Garage de l’École'), kind: ui.PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(d.companyId, 4);
    expect(tester.widget<TextField>(champEntreprise).controller!.text, 'Garage de l’École');
    expect(find.text('École Sainte-Anne'), findsNothing);
    // Texte modifié : l'ancien choix ne tient plus.
    await tester.enterText(champEntreprise, 'zzz');
    await tester.pumpAndSettle();
    expect(d.companyId, isNull);
    expect(find.text(FsStrings.supportCompanyNone), findsOneWidget);
  });

  testWidgets('entreprise : Entrée prend la première proposition, la flèche montre toute la liste', (tester) async {
    await preparer(tester);
    final d = FsTicketDraft();
    await tester.pumpWidget(_app(formulaire(d)));
    await tester.enterText(champEntreprise, 'boul');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(d.companyId, 2);
    await tester.tap(find.byTooltip(FsStrings.supportCompanyList));
    await tester.pumpAndSettle();
    expect(find.text('Atelier Durand'), findsOneWidget);
    expect(find.text('École Sainte-Anne'), findsOneWidget);
  });

  testWidgets('capture d’une fenêtre, puis retrait', (tester) async {
    await preparer(tester);
    final d = FsTicketDraft();
    final prises = <String>[];
    await tester.pumpWidget(_app(formulaire(d, prises: prises)));
    expect(find.text(FsStrings.supportCaptureEmpty), findsOneWidget);
    await tester.tap(find.text(FsStrings.supportCaptureWindow));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Écran principal'), findsNothing);
    await tester.tap(find.text('Imprimantes'));
    await tester.pumpAndSettle();
    expect(prises, ['fenetre:9']);
    expect(d.capture, image);
    expect(find.text('Imprimantes'), findsNothing);
    await tester.tap(find.byTooltip(FsStrings.supportCaptureRemove));
    await tester.pumpAndSettle();
    expect(d.capture, isNull);
  });

  testWidgets('un seul écran : capturé sans demander', (tester) async {
    await preparer(tester);
    sources.removeAt(1);
    final d = FsTicketDraft();
    final prises = <String>[];
    await tester.pumpWidget(_app(formulaire(d, prises: prises)));
    await tester.tap(find.text(FsStrings.supportCaptureScreen));
    await tester.pumpAndSettle();
    expect(prises, ['ecran:0']);
    expect(d.capture, image);
  });

  testWidgets('échec : message, et la capture précédente reste', (tester) async {
    await preparer(tester);
    final d = FsTicketDraft()..capture = image;
    await tester.pumpWidget(_app(formulaire(d, echec: true)));
    await tester.tap(find.text(FsStrings.supportCaptureWindow));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Imprimantes'));
    await tester.pumpAndSettle();
    expect(find.text(FsStrings.supportCaptureFailed), findsOneWidget);
    expect(d.capture, image);
  });

  for (final b in Brightness.values) {
    testWidgets('planche ticket ${b.name}', (tester) async {
      await preparer(tester);
      Future<void> planche(String nom, FsTicketForm form, {Future<void> Function()? avant}) async {
        final cle = GlobalKey();
        await tester.pumpWidget(_app(form, b: b, cle: cle));
        await tester.pumpAndSettle();
        await avant?.call();
        await tester.runAsync(() async {
          for (final e in find.byType(Image).evaluate()) {
            await precacheImage((e.widget as Image).image, e);
          }
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectLater(find.byKey(cle), matchesGoldenFile('captures/ticket-$nom-${b.name}.png'));
        await tester.pumpWidget(const SizedBox());
      }

      await planche('capture', formulaire(FsTicketDraft()..capture = image));
      await planche('entreprise', formulaire(FsTicketDraft()), avant: () async {
        await tester.enterText(champEntreprise, 'ecole');
        await tester.pumpAndSettle();
      });
      await planche('fenetres', formulaire(FsTicketDraft()), avant: () async {
        await tester.tap(find.text(FsStrings.supportCaptureWindow));
        await tester.pumpAndSettle();
      });
      await planche('anonyme', formulaire(FsTicketDraft(), anonyme: true, erreur: FsStrings.supportContactMissing));
    }, tags: ['captures']);
  }
}
