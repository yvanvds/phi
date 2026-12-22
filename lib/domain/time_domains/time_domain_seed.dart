import '../project/entity_address.dart';
import '../project/registry_kinds.dart';
import 'time_domain.dart';

/// The address of `domain.main`, the time domain every project has: a new one
/// from the start, an older one once it is opened (design
/// `docs/design/tracks.md` §6, issues #681 and #745).
final EntityAddress mainTimeDomainAddress = EntityAddress(
  kind: RegistryKinds.domain,
  segments: [mainTimeDomain.name],
);

/// The seeded `domain.main` payload: 120 BPM in 4/4.
const TimeDomain mainTimeDomain = TimeDomain(name: 'main', tempo: 120);
