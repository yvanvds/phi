import '../project/entity_address.dart';
import '../project/registry_kinds.dart';
import 'time_domain.dart';

/// The address of `domain.main`, the time domain every new project has
/// (design `docs/design/tracks.md` §6, issue #681).
final EntityAddress mainTimeDomainAddress = EntityAddress(
  kind: RegistryKinds.domain,
  segments: [mainTimeDomain.name],
);

/// The seeded `domain.main` payload: 120 BPM in 4/4.
const TimeDomain mainTimeDomain = TimeDomain(name: 'main', tempo: 120);
