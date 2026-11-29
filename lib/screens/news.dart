import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../links.dart';
import '../player.dart';
import '../theme.dart';
import '../widgets.dart';

class NewsSeite extends StatelessWidget {
  const NewsSeite({super.key});

  @override
  Widget build(BuildContext context) {
    return Lader<MeldungsListe>(
      laden: ladeNews,
      anzeige: (context, daten, _) {
        final m = daten.meldungen;
        return ListView.separated(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: m.length + 2,
          separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1),
          itemBuilder: (context, j) {
            if (j == 0) {
              return Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: ReiheKnopf(meldungen: m));
            }
            final i = j - 1;
            if (i == m.length) {
              return Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    'Gelesen von ${daten.sprecherin.isEmpty ? 'unserer digitalen Sprecherin' : daten.sprecherin}. '
                    'Vorlesestimme: künstlich erzeugt.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  const HinweisZeile(),
                ]),
              );
            }
            return _MeldungKachel(meldung: m[i]);
          },
        );
      },
    );
  }
}

class _MeldungKachel extends StatelessWidget {
  const _MeldungKachel({required this.meldung});
  final Meldung meldung;

  @override
  Widget build(BuildContext context) {
    final m = meldung;
    if (m.entfernt) {
      return ListTile(title: const Text('Meldung entfernt'), subtitle: m.hinweis.isEmpty ? null : Text(m.hinweis));
    }
    final sp = Spieler.instanz;
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MeldungDetail(meldung: m))),
      child: ListenableBuilder(
        listenable: sp,
        builder: (context, kind) {
          // Die gerade vorgelesene Meldung bekommt den goldenen Strich und einen helleren Grund.
          final jetzt = sp.inReihe && m.audio.isNotEmpty && sp.url == m.audio;
          return Container(
            decoration: BoxDecoration(
              color: jetzt ? KZ.panel : null,
              border: Border(left: BorderSide(color: (m.wichtig || jetzt) ? KZ.gold : Colors.transparent, width: jetzt ? 4 : 3)),
            ),
            padding: const EdgeInsets.fromLTRB(13, 12, 4, 12),
            child: kind,
          );
        },
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([
                if (m.datum != null) tagUndZeit(m.datum!),
                if (m.kategorie.isNotEmpty) m.kategorie.toUpperCase(),
              ].join(' · '), style: KZ.meta),
              const SizedBox(height: 4),
              Text(m.titel, style: KZ.titel(17)),
            ]),
          ),
          if (m.audio.isNotEmpty) _VorlesenKnopf(meldung: m),
        ]),
      ),
    );
  }
}

/// Knopf „Letzte 7 hören“: liest die neuesten Meldungen mit Tondatei nacheinander vor.
class ReiheKnopf extends StatelessWidget {
  const ReiheKnopf({super.key, required this.meldungen, this.hoechstens = 7});
  final List<Meldung> meldungen;
  final int hoechstens;

  @override
  Widget build(BuildContext context) {
    final liste = meldungen.where((m) => !m.entfernt && m.audio.isNotEmpty).take(hoechstens).toList();
    if (liste.length < 2) return const SizedBox.shrink();
    final sp = Spieler.instanz;
    return ListenableBuilder(
      listenable: sp,
      builder: (context, _) {
        final String text;
        final IconData bild;
        if (sp.reiheLaedt) {
          text = 'Lädt …';
          bild = Icons.downloading;
        } else if (!sp.inReihe) {
          text = 'Letzte ${liste.length} hören';
          bild = Icons.record_voice_over_outlined;
        } else if (sp.spielt) {
          text = 'Pause · Meldung ${sp.reiheNr} von ${sp.reiheAnzahl}';
          bild = Icons.pause;
        } else {
          text = 'Weiter · Meldung ${sp.reiheNr} von ${sp.reiheAnzahl}';
          bild = Icons.play_arrow;
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Tooltip(
            message: 'Künstlich erzeugte Stimme',
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: sp.inReihe ? KZ.navy : KZ.gold,
                backgroundColor: sp.inReihe ? KZ.gold : null,
                side: const BorderSide(color: KZ.gold),
                textStyle: const TextStyle(fontFamily: KZ.mono, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w500),
              ),
              icon: Icon(bild, size: 18),
              label: Text(text.toUpperCase()),
              onPressed: () => sp.spieleReihe([for (final m in liste) (url: m.audio, titel: m.titel)]),
            ),
          ),
          if (!sp.inReihe && (sp.reiheFehler ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(sp.reiheFehler!, style: KZ.meta.copyWith(color: const Color(0xFFD08A7A))),
            ),
        ]);
      },
    );
  }
}

class _VorlesenKnopf extends StatelessWidget {
  const _VorlesenKnopf({required this.meldung});
  final Meldung meldung;

  @override
  Widget build(BuildContext context) {
    final sp = Spieler.instanz;
    return ListenableBuilder(
      listenable: sp,
      builder: (context, _) {
        final laeuft = sp.url == meldung.audio && sp.spielt;
        return IconButton(
          tooltip: laeuft ? 'Pause' : 'Vorlesen',
          color: KZ.gold,
          icon: Icon(laeuft ? Icons.pause_circle_outline : Icons.record_voice_over_outlined),
          onPressed: () => sp.spiele(meldung.audio, meldung.titel, art: 'Kurzmeldung', hinweis: 'Anna-Isabell · künstliche Stimme'),
        );
      },
    );
  }
}

class MeldungDetail extends StatelessWidget {
  const MeldungDetail({super.key, required this.meldung});
  final Meldung meldung;

  @override
  Widget build(BuildContext context) {
    final m = meldung;
    final klein = Theme.of(context).textTheme.bodySmall;
    final absaetze = m.text.split(RegExp(r'\n\s*\n')).where((a) => a.trim().isNotEmpty);
    return Scaffold(
      appBar: AppBar(title: const Text('Meldung')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text([
            if (m.datum != null) tagUndZeit(m.datum!),
            if (m.kategorie.isNotEmpty) m.kategorie,
          ].join(' · '), style: klein),
          const SizedBox(height: 6),
          Text(m.titel, style: KZ.titel(24)),
          const SizedBox(height: 12),
          if (m.audio.isNotEmpty)
            Align(alignment: Alignment.centerLeft, child: _VorlesenKnopf(meldung: m)),
          for (final a in absaetze)
            Padding(padding: const EdgeInsets.only(bottom: 12), child: SelectableText(a.trim(), style: const TextStyle(fontSize: 16, height: 1.55))),
          for (final v in m.vermerke) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(v, style: klein)),
          for (final o in m.offenlegung) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(o, style: klein)),
          const SizedBox(height: 8),
          if (m.kennzeichnung.isNotEmpty) Text(m.kennzeichnung, style: klein),
          if (m.stimmeHinweis.isNotEmpty) Text(m.stimmeHinweis, style: klein),
          if (m.quelleUrl.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => oeffne(context, m.quelleUrl),
                child: Text('Quelle öffnen${m.quelleName.isNotEmpty ? ': ${m.quelleName}' : ''}'),
              ),
            ),
          if (m.fusszeile.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(m.fusszeile, style: klein)),
        ],
      ),
      bottomNavigationBar: const MiniSpieler(),
    );
  }
}
