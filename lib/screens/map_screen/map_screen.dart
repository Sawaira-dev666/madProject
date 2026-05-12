import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:location/location.dart';

import '../../providers.dart';
import '../../utils/constants/colors.dart';
import '../../widgets/custom_widgets/add_contact_widget.dart';
import '../../widgets/notifications/notification_widget.dart';
import '../../widgets/notifications/track_me_notification_widget.dart';
import '../tracking_screen/custom_marker.dart';
import '../tracking_screen/track_me_modal.dart';

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  GoogleMapController? mapController;

  final Location location = Location();
  final Set<Marker> markers = {};
  final Set<String> notifiedContacts = {};

  LatLng? userLocation;

  late Future<BitmapDescriptor> dangerMarkerIconFuture;

  final FlutterLocalNotificationsPlugin notificationsPlugin =
  FlutterLocalNotificationsPlugin();

  bool _notificationsReady = false;

  @override
  void initState() {
    super.initState();
    dangerMarkerIconFuture = CustomMarker().createDangerMarker();
    _initNotifications();
    _requestLocationPermission();
  }

  // ---------------- NOTIFICATIONS ----------------
  Future<void> _initNotifications() async {
    if (_notificationsReady) return;

    const android = AndroidInitializationSettings('@mipmap/ic_launcher');

    const settings = InitializationSettings(android: android);

    await notificationsPlugin.initialize(settings);

    _notificationsReady = true;
  }

  Future<void> _showTrackMeNotification(String contactName) async {
    if (notifiedContacts.contains(contactName)) return;

    const androidDetails = AndroidNotificationDetails(
      'track_me_channel',
      'Track Me Alerts',
      channelDescription: 'Emergency tracking alerts',
      importance: Importance.max,
      priority: Priority.high,
    );

    const details = NotificationDetails(android: androidDetails);

    await notificationsPlugin.show(
      0,
      'Track Me Alert',
      '$contactName is sharing live location with you!',
      details,
    );

    notifiedContacts.add(contactName);
  }

  // ---------------- LOCATION ----------------
  Future<void> _requestLocationPermission() async {
    final status = await location.requestPermission();

    if (!mounted) return;

    if (status != PermissionStatus.granted) {
      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Permission Required'),
          content: const Text('Enable location access to continue'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            )
          ],
        ),
      );
      return;
    }

    _getUserLocation();
  }

  Future<void> _getUserLocation() async {
    try {
      final loc = await location.getLocation();

      if (loc.latitude == null || loc.longitude == null) return;

      final position = LatLng(loc.latitude!, loc.longitude!);

      setState(() {
        userLocation = position;

        markers.add(
          Marker(
            markerId: const MarkerId('user'),
            position: position,
            infoWindow: const InfoWindow(title: 'You'),
          ),
        );
      });

      mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(position, 15),
      );
    } catch (e) {
      if (kDebugMode) print("Location error: $e");
    }
  }

  void _onMapCreated(GoogleMapController controller) {
    mapController = controller;
  }

  void _centerUser() {
    if (userLocation != null) {
      mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(userLocation!, 15),
      );
    }
  }

  void _openTrackMe() {
    showModalBottomSheet(
      context: context,
      builder: (_) => const TrackMeModal(),
    );
  }

  // ---------------- BUILD ----------------
  @override
  Widget build(BuildContext context) {
    final unsafePlaces = ref.watch(unsafePlacesStreamProvider);
    final alerts = ref.watch(emergencyContactAlertsStreamProvider);

    return Scaffold(
      body: Stack(
        children: [
          FutureBuilder<BitmapDescriptor>(
            future: dangerMarkerIconFuture,
            builder: (context, snap) {
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final dangerIcon = snap.data!;

              return GoogleMap(
                onMapCreated: _onMapCreated,
                initialCameraPosition: const CameraPosition(
                  target: LatLng(26.6752, 85.1668),
                  zoom: 10,
                ),
                markers: markers,
                myLocationEnabled: true,
                myLocationButtonEnabled: true,
                zoomControlsEnabled: true,
                mapType: MapType.normal,

                onCameraIdle: () {
                  unsafePlaces.whenData((places) {
                    final updated = <Marker>{};

                    for (int i = 0; i < places.length; i++) {
                      final p = places[i];

                      updated.add(
                        Marker(
                          markerId: MarkerId('unsafe_$i'),
                          position: LatLng(
                            p.location.latitude,
                            p.location.longitude,
                          ),
                          infoWindow: InfoWindow(
                            title: p.type,
                            snippet: p.description,
                          ),
                          icon: dangerIcon,
                        ),
                      );
                    }

                    setState(() {
                      markers.removeWhere((m) => m.markerId.value.startsWith('unsafe_'));
                      markers.addAll(updated);
                    });
                  });
                },
              );
            },
          ),

          // ---------------- ALERT UI ----------------
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: alerts.when(
              data: (list) {
                if (list.isEmpty) return const AddContactWidget();

                return Column(
                  children: list.map((item) {
                    final alert = item.alert;

                    if (alert.alertType == 'trackMe') {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        _showTrackMeNotification(item.contactName);
                      });

                      return TrackEmergencyContactLocationNotificationWidget(
                        panickedPersonName: item.contactName,
                        panickedPersonProfilePic: item.contactProfilePic,
                        panickedPersonAlertDetails: alert,
                      );
                    }

                    if (alert.alertType == 'panic') {
                      return NotificationWidget(
                        panickedPersonName: item.contactName,
                        panickedPersonProfilePic: item.contactProfilePic,
                        panickedPersonSafetyCode: alert.safetyCode,
                        panickedPersonAlertDetails: alert,
                      );
                    }

                    return const SizedBox();
                  }).toList(),
                );
              },
              loading: () => const SizedBox(),
              error: (_, __) => const SizedBox(),
            ),
          ),

          // ---------------- TRACK BUTTON ----------------
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 110),
              child: TextButton(
                onPressed: _openTrackMe,
                style: TextButton.styleFrom(
                  backgroundColor: AppColors.secondary,
                ),
                child: const Text(
                  "Track Me",
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),

          // ---------------- CENTER BUTTON ----------------
          Positioned(
            top: 100,
            right: 16,
            child: FloatingActionButton(
              onPressed: _centerUser,
              backgroundColor: Colors.white,
              child: const Icon(
                Icons.my_location,
                color: AppColors.secondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}