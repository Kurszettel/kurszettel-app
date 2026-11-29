import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'format.dart';
import 'theme.dart';

/// Ein gemeinsamer Spieler für Folgen und vorgelesene Meldungen.
/// Läuft über just_audio_background auch bei gesperrtem Bildschirm weiter.
class Spieler extends ChangeNotifier {
  Spieler._() {
    _player.playerStateStream.listen((st) {
      if (inReihe) {
        if (st.processingState == ProcessingState.ready) _reiheBereit = true;
        // Meldung zu Ende: Pause, dann die nächste – oder Schluss nach der letzten.
        if (st.processingState == ProcessingState.completed && _reiheBereit && !_luecke) {
          _reiheBereit = false;
          if (_reiheIndex + 1 < _reihe.length) {
            _wartePause();
          } else {
            stopp();
            return;
          }
        }
      }
      notifyListeners();
    });
  }

  static const _stimme = 'Anna-Isabell · künstliche Stimme';

  /// Pause zwischen zwei Meldungen der Reihe.
  static const _pause = Duration(seconds: 2);

  /// Mehrere Meldungen nacheinander (Knopf „Letzte 7 hören“). Die Reihe spielt jede Meldung
  /// einzeln über denselben Weg wie „Vorlesen“ und wartet dazwischen selbst.
  List<({String url, String titel})> _reihe = const [];
  int _reiheIndex = 0;
  int _reiheLauf = 0; // wird bei jedem Start, Sprung und Stopp erhöht; alte Wartezeiten verfallen
  bool _reiheBereit = false; // die aktuelle Meldung ist geladen und läuft
  bool _luecke = false; // Pause zwischen zwei Meldungen
  bool _lueckeAngehalten = false;

  bool get inReihe => _reihe.isNotEmpty;
  int get reiheNr => _reiheIndex + 1;
  int get reiheAnzahl => _reihe.length;

  /// Letzte Fehlermeldung der Reihe (für die Anzeige am Knopf), sonst null.
  String? reiheFehler;

  /// Startet die Reihe; ein weiterer Aufruf mit laufender Reihe schaltet Pause und Weiter.
  Future<void> spieleReihe(List<({String url, String titel})> eintraege) async {
    final liste = eintraege.where((e) => e.url.isNotEmpty).toList();
    if (liste.isEmpty) return;
    if (inReihe) {
      await umschalten();
      return;
    }
    reiheFehler = null;
    _reihe = liste;
    await _spieleReiheEintrag(0);
  }

  Future<void> _spieleReiheEintrag(int i) async {
    if (!inReihe || i < 0 || i >= _reihe.length) return;
    final lauf = ++_reiheLauf;
    _luecke = false;
    _lueckeAngehalten = false;
    _reiheBereit = false;
    _reiheIndex = i;
    final e = _reihe[i];
    url = e.url;
    titel = e.titel;
    zusatz = 'Meldung ${i + 1} von ${_reihe.length} · $_stimme';
    notifyListeners();
    try {
      await _player.setAudioSource(AudioSource.uri(
        Uri.parse(e.url),
        tag: MediaItem(id: e.url, title: e.titel, album: 'Kurzmeldungen', artist: zusatz),
      ));
      if (lauf != _reiheLauf) return;
      _player.play(); // nicht abwarten: endet erst mit der Meldung
    } catch (err) {
      if (lauf != _reiheLauf) return;
      reiheFehler = 'Meldung ${i + 1} ließ sich nicht abspielen: $err';
      await stopp();
    }
  }

  void _wartePause() {
    final lauf = ++_reiheLauf;
    _luecke = true;
    _lueckeAngehalten = false;
    Future.delayed(_pause, () {
      if (lauf != _reiheLauf || !inReihe || _lueckeAngehalten) return;
      _spieleReiheEintrag(_reiheIndex + 1);
    });
  }

  Future<void> naechste() async {
    if (inReihe && _reiheIndex + 1 < _reihe.length) await _spieleReiheEintrag(_reiheIndex + 1);
  }

  Future<void> vorige() async {
    if (inReihe && _reiheIndex > 0) await _spieleReiheEintrag(_reiheIndex - 1);
  }

  static final Spieler instanz = Spieler._();

  // Keine eigene Kennung für den Spieler: just_audio leitet Abrufe mit gesetzter Kennung über einen
  // lokalen Zwischenserver ohne Verschlüsselung, den Android blockiert – dann spielt nichts.
  final AudioPlayer _player = AudioPlayer();
  String? titel;
  String? url;

  /// Zusatzzeile unter dem Titel, z. B. Kennzeichnung der künstlichen Stimme.
  String? zusatz;

  AudioPlayer get player => _player;
  bool get aktiv => url != null;
  bool get spielt => _luecke ? !_lueckeAngehalten : _player.playing;

  Future<void> spiele(String neueUrl, String neuerTitel, {String bild = '', String art = 'Kurszettel', String? hinweis}) async {
    if (neueUrl.isEmpty) return;
    // Einzelne Meldung oder Folge beendet eine laufende Reihe.
    final warReihe = inReihe;
    _beendeReihe();
    if (url == neueUrl && !warReihe) {
      _player.playing ? await _player.pause() : await _player.play();
      return;
    }
    url = neueUrl;
    titel = neuerTitel;
    zusatz = hinweis;
    notifyListeners();
    try {
      await _player.setAudioSource(AudioSource.uri(
        Uri.parse(neueUrl),
        tag: MediaItem(
          id: neueUrl,
          title: neuerTitel,
          album: art,
          artist: hinweis ?? 'Kurszettel',
          artUri: bild.isEmpty ? null : Uri.parse(bild),
        ),
      ));
      await _player.play();
    } catch (_) {
      url = null;
      titel = null;
      zusatz = null;
      notifyListeners();
    }
  }

  Future<void> umschalten() async {
    if (_luecke) {
      // In der Pause zwischen zwei Meldungen: anhalten oder gleich mit der nächsten weitermachen.
      if (_lueckeAngehalten) {
        await _spieleReiheEintrag(_reiheIndex + 1);
      } else {
        _lueckeAngehalten = true;
        notifyListeners();
      }
      return;
    }
    if (_player.playing) {
      await _player.pause();
    } else {
      _player.play();
    }
  }

  void _beendeReihe() {
    _reiheLauf++;
    _reihe = const [];
    _luecke = false;
    _lueckeAngehalten = false;
    _reiheBereit = false;
  }

  Future<void> stopp() async {
    _beendeReihe();
    await _player.stop();
    url = null;
    titel = null;
    zusatz = null;
    notifyListeners();
  }

  Future<void> springe(int sekunden) async {
    final pos = _player.position + Duration(seconds: sekunden);
    await _player.seek(pos < Duration.zero ? Duration.zero : pos);
  }
}

/// Leiste über der Navigation, solange etwas läuft.
class MiniSpieler extends StatelessWidget {
  const MiniSpieler({super.key});

  @override
  Widget build(BuildContext context) {
    final sp = Spieler.instanz;
    return ListenableBuilder(
      listenable: sp,
      builder: (context, _) {
        if (!sp.aktiv) return const SizedBox.shrink();
        return Material(
          color: KZ.panel,
          child: SafeArea(
            top: false,
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(sp.titel ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: KZ.titel(14)),
                            if ((sp.zusatz ?? '').isNotEmpty)
                              Text(sp.zusatz!, maxLines: 1, overflow: TextOverflow.ellipsis, style: KZ.meta),
                          ],
                        ),
                      ),
                      if (sp.inReihe)
                        IconButton(tooltip: 'Vorige Meldung', icon: const Icon(Icons.skip_previous), onPressed: sp.vorige)
                      else
                        IconButton(tooltip: '15 Sekunden zurück', icon: const Icon(Icons.replay_10), onPressed: () => sp.springe(-15)),
                      IconButton(
                        tooltip: sp.spielt ? 'Pause' : 'Abspielen',
                        color: KZ.gold,
                        icon: Icon(sp.spielt ? Icons.pause_circle_filled : Icons.play_circle_filled, size: 38),
                        onPressed: sp.umschalten,
                      ),
                      if (sp.inReihe)
                        IconButton(tooltip: 'Nächste Meldung', icon: const Icon(Icons.skip_next), onPressed: sp.naechste)
                      else
                        IconButton(tooltip: '30 Sekunden vor', icon: const Icon(Icons.forward_30), onPressed: () => sp.springe(30)),
                      IconButton(tooltip: 'Beenden', icon: const Icon(Icons.close), onPressed: sp.stopp),
                    ],
                  ),
                  StreamBuilder<Duration>(
                    stream: sp.player.positionStream,
                    builder: (context, snap) {
                      final pos = snap.data ?? Duration.zero;
                      final gesamt = sp.player.duration ?? Duration.zero;
                      final wert = gesamt.inMilliseconds > 0 ? pos.inMilliseconds / gesamt.inMilliseconds : 0.0;
                      return Row(
                        children: [
                          Text(laufzeit(pos), style: const TextStyle(fontSize: 12)),
                          Expanded(
                            child: Slider(
                              value: wert.clamp(0.0, 1.0),
                              onChanged: gesamt == Duration.zero
                                  ? null
                                  : (v) => sp.player.seek(Duration(milliseconds: (v * gesamt.inMilliseconds).round())),
                            ),
                          ),
                          Text(laufzeit(gesamt), style: const TextStyle(fontSize: 12)),
                          const SizedBox(width: 8),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
