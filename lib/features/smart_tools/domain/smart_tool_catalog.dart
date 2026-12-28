/// ASKODOX Smart Toolbox registry: ONE list of tools with what each needs
/// and how ready it honestly is. The hub, the chat router and the tests all
/// read this list -- a tool is never shown as working unless it is.
library;

import '../../../core/i18n/app_words.dart';

/// What a tool needs to work.
enum AskodoxToolNeed {
  phoneSensor, // built-in accelerometer / magnetometer / light sensor
  camera,
  cameraAi, // camera + cloud vision model
  arCore, // Google ARCore + a supported phone
  externalSensor,
  bluetoothDevice,
  usbAdapter,
  cloudApi,
  manualInput,
}

/// How ready a tool is in this build.
enum AskodoxToolReadiness {
  /// Pure calculation on the phone; tested by unit tests.
  ready,

  /// Uses the phone's sensors or camera; built, but not yet verified on a
  /// real phone (labelled so in the hub).
  hardwareUnverified,

  /// Needs a device ASKODOX cannot pair with yet.
  needsExternalDevice,

  /// Planned; not built.
  comingSoon,
}

enum AskodoxToolGroup { measure, construction, inspect, money, sensors, devices }

class AskodoxSmartTool {
  const AskodoxSmartTool({
    required this.id,
    required this.nameEn,
    required this.nameTe,
    required this.group,
    required this.needs,
    required this.readiness,
    this.route,
    this.safetyNote,
  });

  final String id;
  final String nameEn;
  final String nameTe;
  final AskodoxToolGroup group;
  final Set<AskodoxToolNeed> needs;
  final AskodoxToolReadiness readiness;

  /// In-app route; null while the tool is not built.
  final String? route;

  /// Shown on the tool and in the hub (e.g. "not a certified instrument").
  final String? safetyNote;

  bool get opens => route != null &&
      (readiness == AskodoxToolReadiness.ready || readiness == AskodoxToolReadiness.hardwareUnverified);

  String name(bool te) => te ? nameTe : askodoxInWords(nameEn);
}

const _notCertified = 'Approximate. Not a certified measuring instrument.';
const _electricalNote = 'Never replaces a certified electrical tester or an electrician.';

const askodoxSmartTools = <AskodoxSmartTool>[
  AskodoxSmartTool(
      id: 'level', nameEn: 'Bubble / spirit level', nameTe: 'బబుల్ లెవెల్', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/level', safetyNote: _notCertified),
  AskodoxSmartTool(
      id: 'inclinometer', nameEn: 'Inclinometer', nameTe: 'వాలు కొలత', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/level', safetyNote: _notCertified),
  AskodoxSmartTool(
      id: 'angle', nameEn: 'Angle finder', nameTe: 'కోణం కొలత', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/level', safetyNote: _notCertified),
  AskodoxSmartTool(
      id: 'protractor', nameEn: 'Protractor (from a photo)', nameTe: 'ప్రొట్రాక్టర్ (ఫోటోతో)', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.camera}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/protractor', safetyNote: _notCertified),
  AskodoxSmartTool(
      id: 'plumb', nameEn: 'Plumb-line assistant', nameTe: 'ప్లంబ్ లైన్', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/level', safetyNote: _notCertified),
  AskodoxSmartTool(
      id: 'ar_tape', nameEn: 'AR measuring tape', nameTe: 'AR కొలత టేప్', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.arCore, AskodoxToolNeed.camera}, readiness: AskodoxToolReadiness.comingSoon),
  AskodoxSmartTool(
      id: 'photo_measure', nameEn: 'Measure from a photo (reference object)', nameTe: 'ఫోటోతో కొలత (రిఫరెన్స్ వస్తువు)',
      group: AskodoxToolGroup.measure, needs: {AskodoxToolNeed.camera, AskodoxToolNeed.manualInput},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/tools/measure-photo',
      safetyNote: 'Approximate; the reference and the object must be on the same flat surface.'),
  AskodoxSmartTool(
      id: 'photo_count', nameEn: 'Count from a photo', nameTe: 'ఫోటోతో లెక్క',
      group: AskodoxToolGroup.measure, needs: {AskodoxToolNeed.cameraAi},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/tools/count',
      safetyNote: 'Check the dots: tap a wrong dot to remove it, tap a missed item to add it.'),
  AskodoxSmartTool(
      id: 'distance', nameEn: 'Distance meter', nameTe: 'దూరం కొలత', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.arCore}, readiness: AskodoxToolReadiness.comingSoon),
  AskodoxSmartTool(
      id: 'height', nameEn: 'Height meter', nameTe: 'ఎత్తు కొలత', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.arCore}, readiness: AskodoxToolReadiness.comingSoon),
  AskodoxSmartTool(
      id: 'area', nameEn: 'Area & perimeter', nameTe: 'వైశాల్యం & చుట్టుకొలత', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.manualInput}, readiness: AskodoxToolReadiness.ready, route: '/tools/calc/area'),
  AskodoxSmartTool(
      id: 'volume', nameEn: 'Volume', nameTe: 'ఘనపరిమాణం', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.manualInput}, readiness: AskodoxToolReadiness.ready, route: '/tools/calc/volume'),
  AskodoxSmartTool(
      id: 'compass', nameEn: 'Digital compass', nameTe: 'దిక్సూచి', group: AskodoxToolGroup.sensors,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/compass', safetyNote: 'Metal and electronics nearby disturb the reading.'),
  AskodoxSmartTool(
      id: 'magnifier', nameEn: 'Magnifier (photo zoom)', nameTe: 'మాగ్నిఫైయర్ (ఫోటో జూమ్)', group: AskodoxToolGroup.inspect,
      needs: {AskodoxToolNeed.camera}, readiness: AskodoxToolReadiness.hardwareUnverified, route: '/tools/magnifier'),
  AskodoxSmartTool(
      id: 'colour', nameEn: 'Colour picker', nameTe: 'రంగు గుర్తింపు', group: AskodoxToolGroup.inspect,
      needs: {AskodoxToolNeed.camera}, readiness: AskodoxToolReadiness.comingSoon),
  AskodoxSmartTool(
      id: 'light', nameEn: 'Light meter', nameTe: 'వెలుతురు కొలత', group: AskodoxToolGroup.sensors,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.hardwareUnverified, route: '/tools/light',
      safetyNote: 'Phone light sensors are not calibrated; approximate lux only.'),
  AskodoxSmartTool(
      id: 'sound', nameEn: 'Sound-level estimator', nameTe: 'శబ్ద స్థాయి', group: AskodoxToolGroup.sensors,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.hardwareUnverified, route: '/tools/sound',
      safetyNote: 'Relative microphone level unless calibrated; not for legal or occupational noise checks.'),
  AskodoxSmartTool(
      id: 'vibration', nameEn: 'Vibration monitor', nameTe: 'వైబ్రేషన్ చెక్', group: AskodoxToolGroup.sensors,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.comingSoon),
  AskodoxSmartTool(
      id: 'rpm', nameEn: 'RPM estimator', nameTe: 'RPM అంచనా', group: AskodoxToolGroup.sensors,
      needs: {AskodoxToolNeed.phoneSensor}, readiness: AskodoxToolReadiness.comingSoon),
  AskodoxSmartTool(
      id: 'counter', nameEn: 'Object counter', nameTe: 'వస్తువుల లెక్క', group: AskodoxToolGroup.inspect,
      needs: {AskodoxToolNeed.cameraAi}, readiness: AskodoxToolReadiness.comingSoon),
  AskodoxSmartTool(
      id: 'inspect', nameEn: 'AI photo inspection', nameTe: 'AI ఫోటో పరిశీలన', group: AskodoxToolGroup.inspect,
      needs: {AskodoxToolNeed.camera, AskodoxToolNeed.cloudApi}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/inspect',
      safetyNote: 'A photo cannot certify food safety, roadworthiness, health or structural safety.'),
  AskodoxSmartTool(
      id: 'vehicle_report', nameEn: 'Vehicle walk-around report (4 photos + PDF)', nameTe: 'వాహన పరిశీలన రిపోర్ట్ (4 ఫోటోలు + PDF)',
      group: AskodoxToolGroup.inspect, needs: {AskodoxToolNeed.camera, AskodoxToolNeed.cloudApi},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/tools/vehicle-report',
      safetyNote: 'Visual observation only; not a roadworthiness, fitness or insurance certificate.'),
  AskodoxSmartTool(
      id: 'crack', nameEn: 'Crack inspector', nameTe: 'పగుళ్ల పరిశీలన', group: AskodoxToolGroup.inspect,
      needs: {AskodoxToolNeed.camera, AskodoxToolNeed.cloudApi}, readiness: AskodoxToolReadiness.hardwareUnverified,
      route: '/tools/inspect?domain=construction',
      safetyNote: 'Structural safety needs a structural engineer.'),
  AskodoxSmartTool(
      id: 'brick', nameEn: 'Brick / block calculator', nameTe: 'ఇటుకల లెక్క', group: AskodoxToolGroup.construction,
      needs: {AskodoxToolNeed.manualInput}, readiness: AskodoxToolReadiness.ready, route: '/tools/calc/brick'),
  AskodoxSmartTool(
      id: 'cement', nameEn: 'Concrete & plaster (cement, sand)', nameTe: 'సిమెంట్ & ఇసుక లెక్క',
      group: AskodoxToolGroup.construction, needs: {AskodoxToolNeed.manualInput},
      readiness: AskodoxToolReadiness.ready, route: '/tools/calc/cement'),
  AskodoxSmartTool(
      id: 'tile', nameEn: 'Tile & flooring calculator', nameTe: 'టైల్స్ లెక్క', group: AskodoxToolGroup.construction,
      needs: {AskodoxToolNeed.manualInput}, readiness: AskodoxToolReadiness.ready, route: '/tools/calc/tile'),
  AskodoxSmartTool(
      id: 'paint', nameEn: 'Paint calculator', nameTe: 'పెయింట్ లెక్క', group: AskodoxToolGroup.construction,
      needs: {AskodoxToolNeed.manualInput}, readiness: AskodoxToolReadiness.ready, route: '/tools/calc/paint'),
  AskodoxSmartTool(
      id: 'load', nameEn: 'Load & space planner', nameTe: 'లోడ్ & స్థలం ప్లానర్', group: AskodoxToolGroup.measure,
      needs: {AskodoxToolNeed.manualInput}, readiness: AskodoxToolReadiness.ready, route: '/tools/calc/load',
      safetyNote: 'Always respect the vehicle payload and axle limits and secure the load.'),
  AskodoxSmartTool(
      id: 'animal_weight', nameEn: 'Animal weight (experimental)', nameTe: 'జంతువు బరువు (ట్రయల్)',
      group: AskodoxToolGroup.inspect, needs: {AskodoxToolNeed.camera, AskodoxToolNeed.cloudApi},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/tools/inspect?domain=livestock',
      safetyNote: 'Experimental range only; confirm on a weighing scale.'),
  AskodoxSmartTool(
      id: 'income_tax', nameEn: 'Income tax estimate (new vs old)', nameTe: 'ఆదాయపు పన్ను అంచనా',
      group: AskodoxToolGroup.money, needs: {AskodoxToolNeed.cloudApi, AskodoxToolNeed.manualInput},
      readiness: AskodoxToolReadiness.ready, route: '/intel/tax',
      safetyNote: 'Estimate from official rules; confirm with a chartered accountant for filing.'),
  AskodoxSmartTool(
      id: 'gst', nameEn: 'GST registration, composition & amount', nameTe: 'జీఎస్టీ టూల్',
      group: AskodoxToolGroup.money, needs: {AskodoxToolNeed.cloudApi, AskodoxToolNeed.manualInput},
      readiness: AskodoxToolReadiness.ready, route: '/intel/gst',
      safetyNote: 'Check the exact HSN rate and your State limit on the GST portal.'),
  AskodoxSmartTool(
      id: 'fraud_check', nameEn: 'Scam checklists & where to report', nameTe: 'మోసాల చెక్‌లిస్టులు',
      group: AskodoxToolGroup.money, needs: {AskodoxToolNeed.cloudApi},
      readiness: AskodoxToolReadiness.ready, route: '/intel/fraud'),
  AskodoxSmartTool(
      id: 'smart_tricks', nameEn: 'Smart Tricks: buy vs rent, repair vs replace, bulk, unit price',
      nameTe: 'స్మార్ట్ ట్రిక్స్ — ఆదా లెక్కలు', group: AskodoxToolGroup.money,
      needs: {AskodoxToolNeed.cloudApi, AskodoxToolNeed.manualInput}, readiness: AskodoxToolReadiness.ready,
      route: '/intel/tricks'),
  AskodoxSmartTool(
      id: 'bt_scale', nameEn: 'Bluetooth weighing scale (standard BLE)', nameTe: 'బ్లూటూత్ తూకం యంత్రం',
      group: AskodoxToolGroup.devices, needs: {AskodoxToolNeed.bluetoothDevice},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/devices/add',
      safetyNote: 'Works only with scales that use the Bluetooth standard weight profile.'),
  AskodoxSmartTool(
      id: 'moisture', nameEn: 'Moisture sensor', nameTe: 'తేమ సెన్సార్', group: AskodoxToolGroup.devices,
      needs: {AskodoxToolNeed.externalSensor, AskodoxToolNeed.bluetoothDevice},
      readiness: AskodoxToolReadiness.needsExternalDevice),
  AskodoxSmartTool(
      id: 'temperature', nameEn: 'Temperature / humidity sensor (standard BLE)', nameTe: 'ఉష్ణోగ్రత / తేమ సెన్సార్',
      group: AskodoxToolGroup.devices, needs: {AskodoxToolNeed.externalSensor, AskodoxToolNeed.bluetoothDevice},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/devices/add'),
  AskodoxSmartTool(
      id: 'electrical', nameEn: 'Electrical tester', nameTe: 'ఎలక్ట్రికల్ టెస్టర్', group: AskodoxToolGroup.devices,
      needs: {AskodoxToolNeed.externalSensor, AskodoxToolNeed.bluetoothDevice},
      readiness: AskodoxToolReadiness.needsExternalDevice, safetyNote: _electricalNote),
  AskodoxSmartTool(
      id: 'pairing', nameEn: 'My devices / add a Bluetooth device', nameTe: 'నా పరికరాలు / బ్లూటూత్ పరికరం చేర్చు',
      group: AskodoxToolGroup.devices, needs: {AskodoxToolNeed.bluetoothDevice},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/devices'),
  AskodoxSmartTool(
      id: 'smart_home', nameEn: 'Smart home & universal remote (TV, AC, lights)', nameTe: 'స్మార్ట్ హోమ్ & యూనివర్సల్ రిమోట్',
      group: AskodoxToolGroup.devices, needs: {AskodoxToolNeed.cloudApi, AskodoxToolNeed.bluetoothDevice},
      readiness: AskodoxToolReadiness.comingSoon,
      safetyNote: 'Needs each brand\'s official API or a hub; ASKODOX never simulates a remote.'),
  AskodoxSmartTool(
      id: 'walkie', nameEn: 'Push-to-talk (internet walkie-talkie)', nameTe: 'వాకీ-టాకీ (ఇంటర్నెట్)',
      group: AskodoxToolGroup.devices, needs: {AskodoxToolNeed.cloudApi},
      readiness: AskodoxToolReadiness.hardwareUnverified, route: '/ptt',
      safetyNote: 'Needs internet on both phones; not an offline radio.'),
  AskodoxSmartTool(
      id: 'laser', nameEn: 'Laser distance meter', nameTe: 'లేజర్ దూరం మీటర్', group: AskodoxToolGroup.devices,
      needs: {AskodoxToolNeed.bluetoothDevice}, readiness: AskodoxToolReadiness.needsExternalDevice),
];

AskodoxSmartTool? askodoxToolById(String id) {
  for (final tool in askodoxSmartTools) {
    if (tool.id == id) return tool;
  }
  return null;
}

/// The safety line of a tool in the person's language (the list above keeps the English one).
String askodoxToolNote(String note, bool te) => te ? (_notesTe[note] ?? note) : askodoxWordsFor(note);

const _notesTe = <String, String>{
  _notCertified: 'సుమారుగా మాత్రమే చూపిస్తుంది. ఇది సర్టిఫైడ్ కొలత పరికరం కాదు.',
  _electricalNote: 'కరెంట్ పని ఎప్పుడూ ఎలక్ట్రీషియన్‌తోనే చేయించండి. ఇది టెస్టర్ బదులు కాదు.',
  'Approximate; the reference and the object must be on the same flat surface.':
      'సుమారుగా మాత్రమే. రెండు వస్తువులూ ఒకే సమతలం మీద ఉండాలి.',
  'Check the dots: tap a wrong dot to remove it, tap a missed item to add it.':
      'చుక్కలు ఒకసారి చూడండి: తప్పు చుక్క నొక్కితే పోతుంది, వదిలేసిన దాన్ని నొక్కితే చేరుతుంది.',
  'Metal and electronics nearby disturb the reading.': 'దగ్గరలో ఇనుము, కరెంట్ వస్తువులు ఉంటే దిక్కు తప్పు చూపవచ్చు.',
  'Phone light sensors are not calibrated; approximate lux only.': 'ఫోన్ సెన్సార్ సుమారు వెలుతురే చెబుతుంది.',
  'Relative microphone level unless calibrated; not for legal or occupational noise checks.':
      'ఫోన్ మైక్ సుమారు శబ్దమే చెబుతుంది. కేసులకి, అధికారిక చెకింగ్‌కి ఇది పనికిరాదు.',
  'A photo cannot certify food safety, roadworthiness, health or structural safety.':
      'ఫోటో చూసి తిండి, బండి, ఆరోగ్యం, గోడల భద్రత ఖాయం అని చెప్పలేం.',
  'Visual observation only; not a roadworthiness, fitness or insurance certificate.':
      'చూసినంత వరకే చెబుతుంది. ఇది ఫిట్‌నెస్, ఇన్సూరెన్స్ సర్టిఫికెట్ కాదు.',
  'Structural safety needs a structural engineer.': 'గోడ, స్లాబ్ భద్రత ఇంజనీర్ చూసి చెప్పాలి.',
  'Always respect the vehicle payload and axle limits and secure the load.':
      'బండి మోయగలిగినంతే వేయండి. సరుకు గట్టిగా కట్టండి.',
  'Experimental range only; confirm on a weighing scale.': 'సుమారు బరువే. కాటా మీద ఒకసారి చూడండి.',
  'Estimate from official rules; confirm with a chartered accountant for filing.':
      'నియమాల ప్రకారం వేసిన అంచనా. ఫైల్ చేసే ముందు CA ని అడగండి.',
  'Check the exact HSN rate and your State limit on the GST portal.':
      'సరైన HSN రేటు, మీ రాష్ట్ర పరిమితి GST పోర్టల్‌లో ఒకసారి చూడండి.',
  "Needs each brand's official API or a hub; ASKODOX never simulates a remote.":
      'ఒక్కో కంపెనీ అనుమతి కావాలి. ASKODOX రిమోట్‌లా నటించదు.',
  'Needs internet on both phones; not an offline radio.': 'రెండు ఫోన్లలోనూ నెట్ ఉండాలి.',
  'Works only with scales that use the Bluetooth standard weight profile.':
      'మామూలు బ్లూటూత్ పద్ధతిలో పనిచేసే కాటాలతోనే కలుస్తుంది.',
};
