import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'api.dart' show kUserAgent;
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
          // Als Wiedergabeliste endet erst die ganze Reihe; einzeln gespielt folgt die Pause.
          if (!_liste && _reiheIndex + 1 < _reihe.length) {
            _wartePause();
          } else {
            stopp();
            return;
          }
        }
      }
      notifyListeners();
    });
    _player.currentIndexStream.listen((i) {
      // Wiedergabeliste: gerade Stellen sind Meldungen, ungerade die Pause vor der nächsten.
      if (!inReihe || !_liste || i == null || i < 0) return;
      final n = (i + 1) ~/ 2;
      if (n >= _reihe.length) return;
      _reiheIndex = n;
      url = _reihe[n].url;
      titel = _reihe[n].titel;
      zusatz = 'Meldung ${n + 1} von ${_reihe.length} · $_stimme';
      notifyListeners();
    });
    _player.playbackEventStream.listen((_) {}, onError: (Object e, StackTrace st) {
      // Fehler mitten in der Wiedergabeliste: ab der laufenden Meldung einzeln weiterspielen.
      if (inReihe && _liste) {
        _liste = false;
        _spieleReiheEintrag(_reiheIndex);
      }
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
  bool _liste = false; // Reihe läuft als Wiedergabeliste des Spielers (sonst einzeln mit Zeitgeber)
  bool _luecke = false; // Pause zwischen zwei Meldungen (nur einzeln gespielt)
  bool _lueckeAngehalten = false;

  bool get inReihe => _reihe.isNotEmpty;
  int get reiheNr => _reiheIndex + 1;
  int get reiheAnzahl => _reihe.length;

  /// Letzte Fehlermeldung der Reihe (für die Anzeige am Knopf), sonst null.
  String? reiheFehler;

  /// Die Tondateien der Reihe werden gerade aufs Gerät geholt.
  bool reiheLaedt = false;

  /// Tondateien der Reihe auf dem Gerät (Adresse → Dateipfad). Die Reihe spielt von dort,
  /// damit sie bei ausgeschaltetem Bildschirm nicht von der Verbindung abhängt.
  final Map<String, String> _lokal = {};

  AudioSource _quelle(String adresse, MediaItem marke) {
    final pfad = _lokal[adresse];
    if (pfad != null) return AudioSource.file(pfad, tag: marke);
    return AudioSource.uri(Uri.parse(adresse), tag: marke);
  }

  /// Holt die Tondateien in den Zwischenspeicher der App. Was nicht gelingt, wird später gestreamt.
  Future<void> _holeDateien(List<({String url, String titel})> liste) async {
    if (kIsWeb) return;
    try {
      final ordner = Directory('${Directory.systemTemp.path}/kurszettel-reihe');
      if (!await ordner.exists()) await ordner.create(recursive: true);
      // Aufräumen: Dateien, die älter als zwei Tage sind.
      final grenze = DateTime.now().subtract(const Duration(days: 2));
      await for (final f in ordner.list()) {
        if (f is File && (await f.lastModified()).isBefore(grenze)) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
      await Future.wait(liste.map((e) async {
        try {
          final u = Uri.parse(e.url);
          final name = u.pathSegments.isEmpty ? 'ton' : u.pathSegments.last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
          final marke = u.query.isEmpty ? '' : '${u.query.hashCode.toUnsigned(32)}-';
          final datei = File('${ordner.path}/$marke$name');
          if (!(await datei.exists()) || await datei.length() < 1000) {
            final r = await http.get(u, headers: {'User-Agent': kUserAgent}).timeout(const Duration(seconds: 25));
            if (r.statusCode != 200 || r.bodyBytes.length < 1000) return;
            await datei.writeAsBytes(r.bodyBytes, flush: true);
          }
          _lokal[e.url] = datei.path;
        } catch (_) {}
      }));
    } catch (_) {}
  }

  /// Startet die Reihe; ein weiterer Aufruf mit laufender Reihe schaltet Pause und Weiter.
  Future<void> spieleReihe(List<({String url, String titel})> eintraege) async {
    final liste = eintraege.where((e) => e.url.isNotEmpty).toList();
    if (liste.isEmpty) return;
    if (inReihe) {
      await umschalten();
      return;
    }
    if (reiheLaedt) return;
    reiheFehler = null;
    reiheLaedt = true;
    notifyListeners();
    await _holeDateien(liste);
    reiheLaedt = false;
    _reihe = liste;
    // Erst als Wiedergabeliste mit stillen Zwischenstücken: Der Spieler bleibt durchgehend aktiv,
    // das Gerät hält Verbindung und Wachzustand auch bei ausgeschaltetem Bildschirm.
    final lauf = ++_reiheLauf;
    _liste = true;
    _luecke = false;
    _lueckeAngehalten = false;
    _reiheBereit = false;
    _reiheIndex = 0;
    url = liste.first.url;
    titel = liste.first.titel;
    zusatz = 'Meldung 1 von ${liste.length} · $_stimme';
    notifyListeners();
    try {
      await _player.setAudioSources(
        [
          for (var k = 0; k < liste.length; k++) ...[
            if (k > 0)
              AudioSource.asset(
                'assets/ton/pause-2s.mp3',
                tag: MediaItem(id: 'pause-$k', title: liste[k].titel, album: 'Kurzmeldungen', artist: _stimme),
              ),
            _quelle(liste[k].url, MediaItem(id: liste[k].url, title: liste[k].titel, album: 'Kurzmeldungen', artist: _stimme)),
          ],
        ],
        initialIndex: 0,
        initialPosition: Duration.zero,
      );
      if (lauf != _reiheLauf) return;
      _player.play(); // nicht abwarten: endet erst mit der Reihe
      // Sicherung: Läuft die Liste nach acht Sekunden nicht, einzeln spielen.
      Future.delayed(const Duration(seconds: 8), () {
        if (lauf == _reiheLauf && inReihe && _liste && !_reiheBereit) _spieleReiheEintrag(0);
      });
    } catch (_) {
      if (lauf != _reiheLauf) return;
      // Liste ließ sich nicht laden: einzeln spielen wie in Fassung 0.4.2.
      await _spieleReiheEintrag(0);
    }
  }

  Future<void> _spieleReiheEintrag(int i, {int versuch = 1}) async {
    if (!inReihe || i < 0 || i >= _reihe.length) return;
    final lauf = ++_reiheLauf;
    _liste = false;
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
      await _player.setAudioSource(_quelle(e.url, MediaItem(id: e.url, title: e.titel, album: 'Kurzmeldungen', artist: zusatz)));
      if (lauf != _reiheLauf) return;
      _player.play(); // nicht abwarten: endet erst mit der Meldung
    } catch (err) {
      if (lauf != _reiheLauf) return;
      if (versuch < 3) {
        // Verbindung kann bei ausgeschaltetem Bildschirm kurz fehlen: zweimal neu versuchen.
        await Future.delayed(const Duration(seconds: 2));
        if (lauf != _reiheLauf) return;
        return _spieleReiheEintrag(i, versuch: versuch + 1);
      }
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
    if (!inReihe || _reiheIndex + 1 >= _reihe.length) return;
    if (_liste) {
      await _player.seek(Duration.zero, index: (_reiheIndex + 1) * 2);
    } else {
      await _spieleReiheEintrag(_reiheIndex + 1);
    }
  }

  Future<void> vorige() async {
    if (!inReihe || _reiheIndex <= 0) return;
    if (_liste) {
      await _player.seek(Duration.zero, index: (_reiheIndex - 1) * 2);
    } else {
      await _spieleReiheEintrag(_reiheIndex - 1);
    }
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
    _liste = false;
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
