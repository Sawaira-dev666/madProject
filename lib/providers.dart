import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safeguardher_flutter_app/utils/logging/logger.dart';

import 'models/alert_model.dart';
import 'models/alert_with_contact_model.dart';
import 'models/emergency_contact_model.dart';
import 'models/track_me_alert_model.dart';
import 'models/unsafe_place_model.dart';
import 'models/user_model.dart';

// ======================================================
// FETCH UNSAFE PLACES
// ======================================================

Future<List<UnsafePlace>> fetchUnsafePlaces() async {
  try {
    final snapshot = await FirebaseFirestore.instance
        .collection('unsafe_places')
        .doc('unsafe_places')
        .get();

    if (!snapshot.exists) {
      logger.w('No unsafe places document found.');
      return [];
    }

    final data = snapshot.data();
    if (data == null) return [];

    final placesList = data['place'] as List<dynamic>? ?? [];

    return placesList
        .map((place) => UnsafePlace.fromFirestore(place))
        .toList();
  } catch (e) {
    logger.e('Error fetching unsafe places: $e');
    return [];
  }
}

// ======================================================
// FETCH USER ALERTS
// ======================================================

Future<List<Alert>> fetchUserAlerts(String phoneNumber) async {
  try {
    final alertsSnapshot = await FirebaseFirestore.instance
        .collection('users')
        .doc(phoneNumber)
        .collection('alerts')
        .get();

    if (alertsSnapshot.docs.isEmpty) {
      logger.w('No alerts found for user $phoneNumber');
      return [];
    }

    return alertsSnapshot.docs.map((doc) {
      return Alert.fromFirestore(doc.data(), doc.id);
    }).toList();
  } catch (e) {
    logger.e('Error fetching user alerts: $e');
    return [];
  }
}

// ======================================================
// FETCH EMERGENCY CONTACT ALERTS
// ======================================================

Future<List<Alert>> fetchEmergencyContactAlerts(
    List<String> emergencyContactOf,
    ) async {
  List<Alert> emergencyContactAlerts = [];

  for (final contactNumber in emergencyContactOf) {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('users')
          .doc(contactNumber)
          .collection('alerts')
          .get();

      final alerts = snapshot.docs.map((doc) {
        return Alert.fromFirestore(doc.data(), doc.id);
      }).toList();

      emergencyContactAlerts.addAll(alerts);
    } catch (e) {
      logger.e(
        'Error fetching alerts for contact $contactNumber: $e',
      );
    }
  }

  return emergencyContactAlerts;
}

// ======================================================
// USER STREAM PROVIDER
// ======================================================

final userStreamProvider = StreamProvider<User?>((ref) async* {
  final prefs = await SharedPreferences.getInstance();

  final phoneNumber = prefs.getString('phoneNumber');

  logger.d('Phone number in providers: $phoneNumber');

  if (phoneNumber == null || phoneNumber.isEmpty) {
    yield User.empty();
    return;
  }

  final userDocRef =
  FirebaseFirestore.instance.collection('users').doc(phoneNumber);

  await for (final snapshot in userDocRef.snapshots()) {
    if (!snapshot.exists) {
      yield User.empty();
      continue;
    }

    try {
      final userData = snapshot.data();

      if (userData == null) {
        yield User.empty();
        continue;
      }

      // ==================================================
      // UNSAFE PLACES
      // ==================================================

      final unsafePlaces = await fetchUnsafePlaces();

      // ==================================================
      // EMERGENCY CONTACTS
      // ==================================================

      List<EmergencyContact> emergencyContacts = [];

      final contactsList =
          userData['emergency_contacts'] as List<dynamic>? ?? [];

      emergencyContacts = contactsList.map((contact) {
        if (contact is Map<String, dynamic>) {
          return EmergencyContact.fromFirestore(contact);
        }

        return EmergencyContact(
          name: '',
          number: '',
          profilePic:
          'assets/placeholders/default_profile_pic.png',
        );
      }).toList();

      // ==================================================
      // USER ALERTS
      // ==================================================

      final myAlerts = await fetchUserAlerts(phoneNumber);

      // ==================================================
      // EMERGENCY CONTACT OF
      // ==================================================

      List<String> emergencyContactOf = [];

      final emergencyContactOfData =
      userData['emergency_contact_of'];

      if (emergencyContactOfData is List) {
        emergencyContactOf =
        List<String>.from(emergencyContactOfData);
      } else if (emergencyContactOfData is String) {
        emergencyContactOf = [emergencyContactOfData];
      }

      // ==================================================
      // EMERGENCY CONTACT ALERTS
      // ==================================================

      final myEmergencyContactAlerts =
      await fetchEmergencyContactAlerts(
        emergencyContactOf,
      );

      // ==================================================
      // RETURN USER
      // ==================================================

      yield User(
        name: userData['name'] ?? '',
        pwd: userData['pwd'] ?? '',
        profilePic: userData['profilePicUrl'] ??
            'assets/placeholders/default_profile_pic.png',
        email: userData['email'] ?? '',
        dob: userData['DOB'] ?? '',
        emergencyContacts: emergencyContacts,
        myAlerts: myAlerts,
        myEmergencyContactAlerts: myEmergencyContactAlerts,
        unsafePlaces: unsafePlaces,
        documentRef: userDocRef,
        emergencyContactOf: emergencyContactOf,
      );
    } catch (e) {
      logger.e('Error processing user data: $e');
      yield User.empty();
    }
  }
});

// ======================================================
// UNSAFE PLACES STREAM PROVIDER
// ======================================================

final unsafePlacesStreamProvider =
StreamProvider<List<UnsafePlace>>((ref) async* {
  try {
    yield* FirebaseFirestore.instance
        .collection('unsafe_places')
        .doc('unsafe_places')
        .snapshots()
        .map((snapshot) {
      if (!snapshot.exists) return [];

      final data = snapshot.data();

      if (data == null) return [];

      final placesList = data['place'] as List<dynamic>? ?? [];

      return placesList
          .map((place) => UnsafePlace.fromFirestore(place))
          .toList();
    });
  } catch (e) {
    logger.e('Error streaming unsafe places: $e');
    yield [];
  }
});

// ======================================================
// EMERGENCY CONTACT ALERTS STREAM
// ======================================================
final emergencyContactAlertsStreamProvider =
StreamProvider<List<AlertWithContact>>((ref) async* {
  final userAsyncValue = ref.watch(userStreamProvider);

  final user = userAsyncValue.value;

  if (user == null) {
    yield [];
    return;
  }

  final List<String> emergencyContactOf = user.emergencyContactOf ?? [];

  if (emergencyContactOf.isEmpty) {
    yield [];
    return;
  }

  final streams = emergencyContactOf.map((contactNumber) {
    return FirebaseFirestore.instance
        .collection('users')
        .doc(contactNumber)
        .collection('alerts')
        .where('isActive', isEqualTo: true)
        .snapshots()
        .asyncMap((snapshot) async {
      final alerts = snapshot.docs.map((doc) {
        return Alert.fromFirestore(doc.data(), doc.id);
      }).toList();

      final contactDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(contactNumber)
          .get();

      final contactData = contactDoc.data() ?? {};

      final contactName = contactData['name'] ?? 'Unknown';

      final contactProfilePic = contactData['profilePicUrl'] ??
          'assets/placeholders/default_profile_pic.png';

      return alerts.map((alert) {
        return AlertWithContact(
          alert: alert,
          contactName: contactName,
          contactProfilePic: contactProfilePic,
        );
      }).toList();
    });
  }).toList();

  yield* CombineLatestStream.list(streams).map(
        (listOfAlertsLists) =>
        listOfAlertsLists.expand((e) => e).toList(),
  );
});
// ======================================================
// EMERGENCY CONTACTS PROVIDER
// ======================================================

final emergencyContactsProvider =
Provider<List<EmergencyContact>>((ref) {
  final userAsyncValue = ref.watch(userStreamProvider);

  return userAsyncValue.when(
    data: (user) => user?.emergencyContacts ?? [],
    loading: () => [],
    error: (_, __) => [],
  );
});

// ======================================================
// TRACK ME ACTIVE ALERT PROVIDER
// ======================================================

final myTrackMeAlertsActiveProvider =
StreamProvider<TrackMeAlert>((ref) {
  final userAsyncValue = ref.watch(userStreamProvider);

  if (userAsyncValue.isLoading ||
      !userAsyncValue.hasValue ||
      userAsyncValue.value == null) {
    return Stream.value(TrackMeAlert.empty());
  }

  final phoneNumber =
      userAsyncValue.value!.documentRef.id;

  return FirebaseFirestore.instance
      .collection('users')
      .doc(phoneNumber)
      .collection('alerts')
      .where('isActive', isEqualTo: true)
      .where('type', isEqualTo: 'trackMe')
      .snapshots()
      .asyncMap((snapshot) {
    if (snapshot.docs.isNotEmpty) {
      final alertData = snapshot.docs.first.data();

      logger.d(
        'Found active alerts: ${snapshot.docs.length}',
      );

      return TrackMeAlert.fromFirestore(
        alertData,
        snapshot.docs.first.id,
      );
    }

    return TrackMeAlert.empty();
  });
});

// ======================================================
// STATE PROVIDERS
// ======================================================

final selectedContactsProvider =
StateProvider<List<int>>((ref) => []);

final searchQueryProvider =
StateProvider<String>((ref) => '');

final selectedOptionProvider =
StateProvider<int>((ref) => 1);