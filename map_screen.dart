import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

const _texts = {
  'ary': {
    'name': 'الدارجة', 'search': 'فين بغيتي تمشي؟', 'gps': 'شعل GPS وعطي الإذن',
    'wait': 'تسنى حتى نلقاو موقعك', 'none': 'ما لقيناش هاد البلاصة',
    'net': 'شوف الأنترنيت وعاود', 'arrived': 'وصلتي', 'left': 'باقي', 'cancel': 'حبس'
  },
  'ar': {
    'name': 'العربية', 'search': 'إلى أين تريد الذهاب؟', 'gps': 'شغل GPS واسمح بالموقع',
    'wait': 'انتظر تحديد موقعك', 'none': 'لم نجد هذا المكان',
    'net': 'تحقق من الإنترنت وأعد المحاولة', 'arrived': 'وصلت', 'left': 'المتبقي', 'cancel': 'إلغاء'
  },
  'fr': {
    'name': 'Français', 'search': 'Où voulez-vous aller ?', 'gps': 'Activez le GPS et autorisez la position',
    'wait': 'Position en cours de recherche', 'none': 'Lieu introuvable',
    'net': 'Vérifiez internet et réessayez', 'arrived': 'Arrivé', 'left': 'Reste', 'cancel': 'Annuler'
  },
  'en': {
    'name': 'English', 'search': 'Where do you want to go?', 'gps': 'Turn on GPS and allow location',
    'wait': 'Finding your position', 'none': 'Place not found',
    'net': 'Check your internet and retry', 'arrived': 'Arrived', 'left': 'Left', 'cancel': 'Cancel'
  },
};

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static const _casablanca = LatLng(33.5731, -7.5898);

  final _map = MapController();
  final _search = TextEditingController();
  StreamSubscription<Position>? _sub;
  LatLng? _me;
  LatLng? _destination;
  List<LatLng> _route = [];
  double? _remaining; // metres
  String _lang = 'ary';
  String? _message;
  bool _follow = true;
  bool _mapReady = false;
  bool _busy = false;
  bool _arrived = false;
  int _request = 0;
  DateTime _lastRoute = DateTime(2000);

  String _t(String key) => _texts[_lang]![key]!;

  @override
  void initState() {
    super.initState();
    _startLocation();
  }

  Future<void> _startLocation() async {
    await _sub?.cancel();
    if (!await Geolocator.isLocationServiceEnabled()) return _show('gps');
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
    }
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
      return _show('gps');
    }
    if (!mounted) return;
    _sub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high, distanceFilter: 5),
    ).listen(_onPosition, onError: (_) => _show('gps'));
  }

  void _onPosition(Position p) {
    if (!mounted) return;
    final here = LatLng(p.latitude, p.longitude);
    setState(() => _me = here);
    if (_follow && _mapReady) _map.move(here, 17);
    _updateProgress();
  }

  void _show(String key) {
    if (mounted) setState(() => _message = _t(key));
  }

  Future<dynamic> _getJson(Uri url) async {
    final client = HttpClient()
      ..userAgent = 'darija_gps/0.2 (ma.example.darija_gps)'
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(url);
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw const HttpException('bad status');
      return jsonDecode(await response.transform(utf8.decoder).join());
    } finally {
      client.close();
    }
  }

  Future<void> _searchPlace(String query) async {
    if (query.trim().isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final near = _me ?? _casablanca;
      final results = await _getJson(
          Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': query.trim(),
        'format': 'json',
        'limit': '5',
        'countrycodes': 'ma',
        'viewbox':
            '${near.longitude - 0.3},${near.latitude + 0.3},${near.longitude + 0.3},${near.latitude - 0.3}',
      })) as List;
      if (!mounted) return;
      setState(() => _busy = false);
      if (results.isEmpty) return _show('none');
      final choice = await showModalBottomSheet<Map>(
        context: context,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final r in results)
                ListTile(
                  leading: const Icon(Icons.place),
                  title: Text(r['display_name'] as String,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(context, r as Map),
                ),
            ],
          ),
        ),
      );
      if (choice == null) return;
      _setDestination(LatLng(double.parse(choice['lat'] as String),
          double.parse(choice['lon'] as String)));
    } catch (_) {
      if (mounted) setState(() => _busy = false);
      _show('net');
    }
  }

  void _setDestination(LatLng point) {
    FocusScope.of(context).unfocus();
    setState(() {
      _destination = point;
      _route = [];
      _remaining = null;
      _arrived = false;
      _message = null;
      _follow = true;
    });
    _loadRoute();
  }

  Future<void> _loadRoute() async {
    final from = _me;
    final to = _destination;
    if (to == null) return;
    if (from == null) return _show('wait');
    final id = ++_request;
    _lastRoute = DateTime.now();
    try {
      final data = await _getJson(Uri.https(
          'router.project-osrm.org',
          '/route/v1/driving/${from.longitude},${from.latitude};${to.longitude},${to.latitude}',
          {'overview': 'full', 'geometries': 'geojson'}));
      if (!mounted || id != _request) return;
      final route = data['routes'][0];
      setState(() {
        _route = [
          for (final c in route['geometry']['coordinates'] as List)
            LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())
        ];
        _remaining = (route['distance'] as num).toDouble();
        _message = null;
      });
      _updateProgress();
    } catch (_) {
      if (mounted && id == _request) _show('net');
    }
  }

  double _metres(LatLng a, LatLng b) => Geolocator.distanceBetween(
      a.latitude, a.longitude, b.latitude, b.longitude);

  // Distance left along the road, from the closest point of the route.
  void _updateProgress() {
    final me = _me;
    if (me == null || _destination == null || _arrived) return;
    if (_route.length < 2) {
      if (DateTime.now().difference(_lastRoute).inSeconds >= 15) _loadRoute();
      return;
    }
    final k = math.cos(me.latitude * math.pi / 180);
    var best = double.infinity;
    var index = 0;
    var point = _route.first;
    for (var i = 0; i < _route.length - 1; i++) {
      final a = _route[i], b = _route[i + 1];
      final dx = (b.longitude - a.longitude) * k;
      final dy = b.latitude - a.latitude;
      final length = dx * dx + dy * dy;
      final t = length == 0
          ? 0.0
          : (((me.longitude - a.longitude) * k * dx +
                      (me.latitude - a.latitude) * dy) /
                  length)
              .clamp(0.0, 1.0)
              .toDouble();
      final p = LatLng(a.latitude + dy * t,
          a.longitude + (b.longitude - a.longitude) * t);
      final d = _metres(me, p);
      if (d < best) {
        best = d;
        index = i;
        point = p;
      }
    }
    if (best > 60) {
      if (DateTime.now().difference(_lastRoute).inSeconds >= 15) _loadRoute();
      return;
    }
    var left = _metres(point, _route[index + 1]);
    for (var i = index + 1; i < _route.length - 1; i++) {
      left += _metres(_route[i], _route[i + 1]);
    }
    setState(() {
      _arrived = left <= 25;
      _remaining = _arrived ? 0 : left;
    });
  }

  void _cancel() {
    _request++;
    _search.clear();
    setState(() {
      _destination = null;
      _route = [];
      _remaining = null;
      _arrived = false;
      _message = null;
    });
  }

  String get _distanceText {
    final m = _remaining!;
    if (m >= 1000) return '${(m / 1000).toStringAsFixed(1)} km';
    return '${m.round()} m';
  }

  @override
  void dispose() {
    _sub?.cancel();
    _search.dispose();
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = _lang == 'ary' || _lang == 'ar';
    final colors = Theme.of(context).colorScheme;
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Scaffold(
        body: Stack(
          children: [
            FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: _casablanca,
                initialZoom: 13,
                onMapReady: () {
                  _mapReady = true;
                  if (_me != null) _map.move(_me!, 17);
                },
                onPositionChanged: (_, hasGesture) {
                  if (hasGesture) _follow = false;
                },
                onLongPress: (_, point) => _setDestination(point),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'ma.example.darija_gps',
                ),
                if (_route.length > 1)
                  PolylineLayer(polylines: [
                    Polyline(
                        points: _route,
                        strokeWidth: 7,
                        color: const Color(0xFF1565C0)),
                  ]),
                MarkerLayer(markers: [
                  if (_destination != null)
                    Marker(
                      point: _destination!,
                      width: 48,
                      height: 48,
                      alignment: Alignment.topCenter,
                      child: const Icon(Icons.location_on,
                          size: 48, color: Color(0xFFC1272D)),
                    ),
                  if (_me != null)
                    Marker(
                      point: _me!,
                      width: 44,
                      height: 44,
                      child: const Icon(Icons.navigation,
                          size: 40, color: Color(0xFF0D47A1)),
                    ),
                ]),
              ],
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _search,
                              textInputAction: TextInputAction.search,
                              onSubmitted: _searchPlace,
                              decoration: InputDecoration(
                                hintText: _t('search'),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.all(16),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.search),
                            onPressed: () => _searchPlace(_search.text),
                          ),
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.language),
                            onSelected: (v) => setState(() {
                              _lang = v;
                              _message = null;
                            }),
                            itemBuilder: (_) => [
                              for (final e in _texts.entries)
                                PopupMenuItem(
                                    value: e.key, child: Text(e.value['name']!)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (_busy) const LinearProgressIndicator(),
                    if (_message != null)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(_message!,
                              style: const TextStyle(fontSize: 18)),
                        ),
                      ),
                    if (_destination != null && _remaining != null)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Card(
                          color: colors.primaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              children: [
                                Text(_arrived ? _t('arrived') : _t('left'),
                                    style: const TextStyle(fontSize: 18)),
                                Text(_distanceText,
                                    textDirection: TextDirection.ltr,
                                    style: const TextStyle(
                                        fontSize: 34,
                                        fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const Positioned(
              left: 4,
              bottom: 4,
              child: ColoredBox(
                color: Colors.white70,
                child: Text('© OpenStreetMap contributors',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(fontSize: 11, color: Colors.black)),
              ),
            ),
          ],
        ),
        floatingActionButton: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_destination != null) ...[
              FloatingActionButton.extended(
                heroTag: 'cancel',
                onPressed: _cancel,
                icon: const Icon(Icons.close),
                label: Text(_t('cancel')),
              ),
              const SizedBox(height: 12),
            ],
            FloatingActionButton.large(
              heroTag: 'me',
              onPressed: () {
                _follow = true;
                if (_me == null) {
                  _startLocation();
                } else if (_mapReady) {
                  _map.move(_me!, 17);
                }
              },
              child: const Icon(Icons.my_location),
            ),
          ],
        ),
      ),
    );
  }
}
