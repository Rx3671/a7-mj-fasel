import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class CastDevice {
  final String id;
  final String name;
  final String locationUrl;
  final String controlUrl;

  CastDevice({
    required this.id,
    required this.name,
    required this.locationUrl,
    required this.controlUrl,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CastDevice && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class CastService extends ChangeNotifier {
  static final CastService _instance = CastService._internal();
  factory CastService() => _instance;
  CastService._internal();

  final List<CastDevice> _devices = [];
  bool _isSearching = false;
  RawDatagramSocket? _socket;
  Timer? _searchTimer;
  CastDevice? _connectedDevice;
  bool _isCasting = false;

  List<CastDevice> get devices => List.unmodifiable(_devices);
  bool get isSearching => _isSearching;
  CastDevice? get connectedDevice => _connectedDevice;
  bool get isCasting => _isCasting;

  Future<void> startDiscovery() async {
    if (_isSearching) return;
    _isSearching = true;
    _devices.clear();
    notifyListeners();

    try {
      // Bind to any IPv4 address on an ephemeral port
      _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _socket!.multicastLoopback = false;

      // SSDP Discovery Multicast Request for MediaRenderer devices
      const String ssdpRequest =
          'M-SEARCH * HTTP/1.1\r\n'
          'HOST: 239.255.255.250:1900\r\n'
          'MAN: "ssdp:discover"\r\n'
          'MX: 3\r\n'
          'ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n'
          'USER-AGENT: Dart/UPnP-Casting\r\n\r\n';

      final List<int> data = utf8.encode(ssdpRequest);
      final InternetAddress multicastAddress = InternetAddress(
        '239.255.255.250',
      );

      // Send search multicast packet
      _socket!.send(data, multicastAddress, 1900);

      // Listen for incoming responses
      _socket!.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          final datagram = _socket!.receive();
          if (datagram != null) {
            final response = utf8.decode(datagram.data, allowMalformed: true);
            _parseSsdpResponse(response);
          }
        }
      });

      // Stop discovery after 5 seconds to conserve network resources
      _searchTimer = Timer(const Duration(seconds: 5), () {
        stopDiscovery();
      });
    } catch (e) {
      debugPrint('[CastService] Discovery initialization failed: $e');
      stopDiscovery();
    }
  }

  void stopDiscovery() {
    _searchTimer?.cancel();
    _searchTimer = null;
    _socket?.close();
    _socket = null;
    _isSearching = false;
    notifyListeners();
  }

  void _parseSsdpResponse(String response) async {
    // Extract location URL from SSDP headers
    final locationMatch = RegExp(
      r'LOCATION\s*:\s*(https?://[^\r\n]+)',
      caseSensitive: false,
    ).firstMatch(response);

    if (locationMatch == null) return;
    final locationUrl = locationMatch.group(1)!.trim();

    // Avoid scanning duplicate locations
    if (_devices.any((d) => d.locationUrl == locationUrl)) return;

    try {
      // Fetch UPnP description XML
      final uri = Uri.parse(locationUrl);
      final xmlResponse = await http
          .get(uri)
          .timeout(const Duration(seconds: 3));
      if (xmlResponse.statusCode != 200) return;

      final xml = xmlResponse.body;

      // Extract device friendly name
      final friendlyNameMatch = RegExp(
        r'<friendlyName>(.*?)</friendlyName>',
        caseSensitive: false,
      ).firstMatch(xml);
      final name = friendlyNameMatch?.group(1) ?? 'Smart TV';

      // Find AVTransport service to extract controlURL
      final serviceListStart = xml.indexOf('<serviceList>');
      if (serviceListStart == -1) return;

      final avTransportIndex = xml.indexOf(
        'urn:schemas-upnp-org:service:AVTransport:1',
        serviceListStart,
      );
      if (avTransportIndex == -1) return;

      final controlUrlMatch = RegExp(
        r'<controlURL>(.*?)</controlURL>',
        caseSensitive: false,
      ).firstMatch(xml.substring(avTransportIndex));

      if (controlUrlMatch == null) return;
      var controlPath = controlUrlMatch.group(1)!.trim();

      // Resolve relative controlURL paths against base location URL
      String controlUrl;
      if (controlPath.startsWith('http')) {
        controlUrl = controlPath;
      } else {
        final port = uri.port == 80 || uri.port == 0 ? '' : ':${uri.port}';
        final base = '${uri.scheme}://${uri.host}$port';
        controlUrl =
            '$base${controlPath.startsWith('/') ? '' : '/'}$controlPath';
      }

      final device = CastDevice(
        id: uri.host,
        name: name,
        locationUrl: locationUrl,
        controlUrl: controlUrl,
      );

      if (!_devices.any((d) => d.id == device.id)) {
        _devices.add(device);
        notifyListeners();
        debugPrint(
          '[CastService] Discovered device: ${device.name} at ${device.id}',
        );
      }
    } catch (e) {
      // Fail silently for unresponsive devices
      debugPrint('[CastService] Error fetching UPnP XML from $locationUrl: $e');
    }
  }

  Future<bool> connectAndCast(CastDevice device, String videoUrl) async {
    _connectedDevice = device;
    _isCasting = true;
    notifyListeners();

    final success = await _setAVTransportUri(videoUrl);
    if (success) {
      return play();
    } else {
      disconnect();
      return false;
    }
  }

  void disconnect() {
    if (_isCasting && _connectedDevice != null) {
      _sendSoapAction('Stop', '');
    }
    _connectedDevice = null;
    _isCasting = false;
    notifyListeners();
  }

  Future<bool> play() async {
    if (!_isCasting || _connectedDevice == null) return false;
    final actionXml = '<InstanceID>0</InstanceID><Speed>1</Speed>';
    return _sendSoapAction('Play', actionXml);
  }

  Future<bool> pause() async {
    if (!_isCasting || _connectedDevice == null) return false;
    final actionXml = '<InstanceID>0</InstanceID>';
    return _sendSoapAction('Pause', actionXml);
  }

  Future<bool> stop() async {
    if (!_isCasting || _connectedDevice == null) return false;
    final actionXml = '<InstanceID>0</InstanceID>';
    return _sendSoapAction('Stop', actionXml);
  }

  Future<bool> seek(Duration position) async {
    if (!_isCasting || _connectedDevice == null) return false;
    final timeStr = _formatTime(position);
    final actionXml =
        '<InstanceID>0</InstanceID><Unit>REL_TIME</Unit><Target>$timeStr</Target>';
    return _sendSoapAction('Seek', actionXml);
  }

  Future<bool> _setAVTransportUri(String videoUrl) async {
    if (_connectedDevice == null) return false;
    final escapedUrl = xmlEscape(videoUrl);
    final isHls = videoUrl.toLowerCase().contains('.m3u8');
    final mimeType = isHls ? 'application/vnd.apple.mpegurl' : 'video/mp4';
    // Supplying DIDL-Lite metadata helps UPnP renderers select their video
    // surface and audio pipeline instead of treating the URL as an unknown
    // resource. The renderer owns fullscreen and sound once playback starts.
    final metadata = xmlEscape(
      '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
      '<item id="0" parentID="-1" restricted="1">'
      '<dc:title>MJ TV</dc:title>'
      '<upnp:class>object.item.videoItem</upnp:class>'
      '<res protocolInfo="http-get:*:$mimeType:*">$videoUrl</res>'
      '</item></DIDL-Lite>',
    );
    final actionXml =
        '<InstanceID>0</InstanceID>'
        '<CurrentURI>$escapedUrl</CurrentURI>'
        '<CurrentURIMetaData>$metadata</CurrentURIMetaData>';
    return _sendSoapAction('SetAVTransportURI', actionXml);
  }

  Future<bool> _sendSoapAction(String action, String actionXml) async {
    if (_connectedDevice == null) return false;

    final soapPayload =
        '<?xml version="1.0" encoding="utf-8"?>\r\n'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">\r\n'
        '  <s:Body>\r\n'
        '    <u:$action xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">\r\n'
        '      $actionXml\r\n'
        '    </u:$action>\r\n'
        '  </s:Body>\r\n'
        '</s:Envelope>\r\n';

    try {
      final response = await http
          .post(
            Uri.parse(_connectedDevice!.controlUrl),
            headers: {
              'Content-Type': 'text/xml; charset="utf-8"',
              'SOAPACTION':
                  '"urn:schemas-upnp-org:service:AVTransport:1#$action"',
            },
            body: soapPayload,
          )
          .timeout(const Duration(seconds: 4));

      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CastService] SOAP Action $action failed: $e');
      return false;
    }
  }

  String _formatTime(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final hours = twoDigits(duration.inHours);
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$hours:$minutes:$seconds';
  }

  static String xmlEscape(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
}
