import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/time_domains/time_domain_codec.dart';

void main() {
  group('TimeDomainCodec', () {
    const codec = TimeDomainCodec();

    test('declares schema version 1', () {
      expect(codec.version, 1);
    });

    test('round-trips a domain (name + tempo + metre)', () {
      const domain = TimeDomain(name: 'drum', tempo: 124, beatsPerBar: 7);
      final decoded = codec.decode(codec.encode(domain), 1)! as TimeDomain;
      expect(decoded, domain);
    });

    test('a payload without a usable metre reads as 4 beats per bar', () {
      for (final metre in [
        const <String, Object?>{},
        const <String, Object?>{'beatsPerBar': null},
        const <String, Object?>{'beatsPerBar': 0},
      ]) {
        final decoded = codec.decode(<String, Object?>{
          'name': 'drum',
          'tempo': 124,
          ...metre,
        }, 1);
        expect(decoded, const TimeDomain(name: 'drum', tempo: 124));
        expect((decoded! as TimeDomain).beatsPerBar, 4);
      }
    });

    test('encodes to a JSON map carrying the name, tempo and metre', () {
      expect(codec.encode(const TimeDomain(name: 'drum', tempo: 124)), {
        'name': 'drum',
        'tempo': 124.0,
        'beatsPerBar': 4,
      });
    });

    test('encodes the map form too', () {
      const map = {'name': 'drum', 'tempo': 124.0, 'beatsPerBar': 7};
      expect(codec.encode(map), map);
    });

    test('null round-trips as null', () {
      expect(codec.encode(null), isNull);
      expect(codec.decode(null, 1), isNull);
    });
  });
}
