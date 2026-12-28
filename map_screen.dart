import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static const _casablanca = LatLng(33.5731, -7.5898);

  final _map = MapController();
  StreamSubscription<Position>? _sub;
  LatLng? _me;
  String? _error;
  bool _follow = true;
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    _startLocation();
  }

  Future<void> _startLocation() async {
    await _sub?.cancel();
    if (!mounted) return;
    setState(() => _error = null);

    if (!await Geolocator.isLocationServiceEnabled()) {
      return _fail('شعل GPS وعاود برك على الزر');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      return _fail('خاص التطبيق الإذن ديال الموقع');
    }
    if (permission == LocationPermission.deniedForever) {
      await Geolocator.openAppSettings();
      return _fail('عطي الإذن ديال الموقع من الإعدادات');
    }
    if (!mounted) return;

    _sub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).listen(
      (p) {
        final here = LatLng(p.latitude, p.longitude);
        setState(() {
          _me = here;
          _error = null;
        });
        if (_follow && _mapReady) _map.move(here, 17);
      },
      onError: (_) => _fail('ما قدرناش نلقاو الموقع'),
    );
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  void _recenter() {
    _follow = true;
    if (_me != null && _mapReady) _map.move(_me!, 17);
    if (_me == null || _error != null) _startLocation();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
            ),
            children: [
              TileLayer(
                // للتجربة فقط: بدل المزود قبل النشر
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'ma.example.darija_gps',
              ),
              if (_me != null)
                MarkerLayer(markers: [
                  Marker(
                    point: _me!,
                    width: 44,
                    height: 44,
                    child: const Icon(Icons.navigation,
                        size: 40, color: Color(0xFF0D47A1)),
                  ),
                ]),
              const SimpleAttributionWidget(
                source: Text('OpenStreetMap contributors'),
              ),
            ],
          ),
          if (_error != null)
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Card(
                  margin: const EdgeInsets.all(12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_error!,
                        textDirection: TextDirection.rtl,
                        style: const TextStyle(fontSize: 18)),
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
      floatingActionButton: FloatingActionButton.large(
        onPressed: _recenter,
        tooltip: 'موقعي',
        child: const Icon(Icons.my_location),
      ),
    );
  }
}
