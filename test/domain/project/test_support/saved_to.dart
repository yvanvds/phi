import 'package:phi/domain/project/lifecycle/project_controller.dart';

/// Whether [project]'s Save As / Duplicate / first Save into [directory] has
/// **finished**, for an integration test's wait after it starts one from the
/// project menu (issue #617).
///
/// `location` alone does not say so. `ProjectController.saveAs` moves it
/// before it writes the folder (on purpose: the reserved folders are copied
/// first, and patch writes must switch to the new folder right away), so a
/// test that waits only for `location` goes on while the save is still
/// writing — and on a slow disk finds the `.phi` folder missing, or races the
/// rest of the save. Recording [directory] in the recents is `saveAs`'s last
/// step, so this waits for that too.
///
/// [directory] must not be in the recents before the save starts, or this
/// holds too early: save into a fresh folder.
bool savedTo(ProjectController project, String directory) =>
    project.location.value == directory &&
    project.recentProjects.value.contains(directory);

/// What a failed [savedTo] wait saw, for its failure message.
String saveState(ProjectController project) =>
    'location: ${project.location.value}, '
    'recents: ${project.recentProjects.value}, '
    'dirty: ${project.isDirty.value}';
