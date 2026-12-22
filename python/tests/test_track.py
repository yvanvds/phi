"""The ``track`` namespace (issue #696, docs/design/tracks.md §10).

The addresses and values asserted here are what the host's dispatcher reads:
``control_plane_track_test.dart`` and ``live_code_track_test.dart`` publish the
same ones.
"""

import unittest

from _support import PhiTestCase

import phi

BASS = "phi._sync_track('track.bass', 'track', 0.8, [True, False], " \
    "{'filter': {'active': 1.0, 'cutoff': 1000.0}, 'loop': {'length': 4.0}})"


class TrackTestCase(PhiTestCase):
    def setUp(self):
        super().setUp()
        self.sync("phi._sync_replace(['clip.intro', 'clip.fills.one', "
                  "'track.bass', 'track.drums', 'track.drums.kick', "
                  "'track.verb'])")
        self.sync(BASS)
        self.sync("phi._sync_track('track.drums', 'group', 0.5, [], "
                  "{'comp': {'ratio': 4.0}})")
        self.sync("phi._sync_track('track.drums.kick', 'track', 1.0, [], {})")
        self.sync("phi._sync_track('track.verb', 'return', 1.0, [], {})")

    def sync(self, script):
        """Run a script as the host's mirror pushes it."""
        exec(script, {'phi': phi})

    def assert_sent(self, *messages):
        self.assertEqual(self.sent, list(messages))

    def assert_raises(self, error, text, call):
        with self.assertRaises(error) as caught:
            call()
        self.assertIn(text, str(caught.exception))
        self.assert_sent()


class ClipVerbsTest(TrackTestCase):
    def test_play(self):
        phi.track.bass.play(phi.clip.intro)
        phi.track.bass.play(phi.clip.intro, transpose=7)
        phi.track.drums.kick.play(
            phi.clip.fills.one, transpose=-5, quantize='none')
        self.assert_sent(
            ('phi.ctl.track.bass.play', 'clip.intro'),
            ('phi.ctl.track.bass.play', 'clip.intro transpose=7'),
            ('phi.ctl.track.drums.kick.play',
             'clip.fills.one transpose=-5 quantize=none'),
        )

    def test_play_needs_a_clip(self):
        bass, clip = phi.track.bass, phi.clip
        self.assert_raises(
            TypeError, 'such as clip.intro', lambda: bass.play('clip.intro'))
        self.assert_raises(
            TypeError, 'such as clip.intro', lambda: bass.play(bass))
        self.assert_raises(
            TypeError, 'a group', lambda: bass.play(clip.fills))
        self.assert_raises(TypeError, 'a group', lambda: bass.play(clip))
        self.assert_raises(
            AttributeError, "'intor'", lambda: bass.play(clip.intor))
        intro = clip.intro
        phi._sync_delete('clip.intro')
        self.assert_raises(
            LookupError, 'no longer', lambda: bass.play(intro))

    def test_play_checks_its_options(self):
        play, intro = phi.track.bass.play, phi.clip.intro
        self.assert_raises(
            ValueError, 'whole', lambda: play(intro, transpose=0.5))
        self.assert_raises(
            ValueError, "'bar', 'beat'", lambda: play(intro, quantize='bars'))

    def test_launch(self):
        phi.track.bass.launch(1)
        phi.track.bass.launch(1, quantize='beat')
        self.assert_sent(
            ('phi.ctl.track.bass.launch', '1'),
            ('phi.ctl.track.bass.launch', '1 quantize=beat'),
        )

    def test_launch_needs_a_filled_slot(self):
        for slot in (0, 2, 3):
            self.assert_raises(
                LookupError,
                'no clip in slot %d' % slot,
                lambda: phi.track.bass.launch(slot),
            )

    def test_stop_a_track_a_group_or_everything(self):
        phi.track.bass.stop()
        phi.track.bass.stop(quantize='none')
        phi.track.drums.stop()
        phi.track.stop()
        self.assert_sent(
            ('phi.ctl.track.bass.stop', 1),
            ('phi.ctl.track.bass.stop', 'quantize=none'),
            ('phi.ctl.track.drums.stop', 1),
            ('phi.ctl.track.stop', 1),
        )

    def test_only_a_track_plays(self):
        intro = phi.clip.intro
        self.assert_raises(
            TypeError, 'needs a track', lambda: phi.track.play(intro))
        self.assert_raises(
            TypeError, 'a group', lambda: phi.track.drums.play(intro))
        self.assert_raises(
            TypeError, 'a return', lambda: phi.track.verb.launch(1))
        self.assert_raises(TypeError, 'a return', phi.track.verb.stop)


class NoteVerbsTest(TrackTestCase):
    def test_note_and_off(self):
        phi.track.bass.note(60)
        phi.track.bass.note(60, 40)
        phi.track.bass.off(60)
        phi.track.bass.off()
        self.assert_sent(
            ('phi.ctl.track.bass.note', [60.0, 100.0]),
            ('phi.ctl.track.bass.note', [60.0, 40.0]),
            ('phi.ctl.track.bass.off', [60.0]),
            ('phi.ctl.track.bass.off', []),
        )

    def test_a_group_has_no_notes(self):
        self.assert_raises(
            TypeError, 'a group', lambda: phi.track.drums.note(60))


class VolumeTest(TrackTestCase):
    def test_volume_goes_straight_to_the_engine(self):
        phi.track.bass.volume = 0.6
        phi.track.bass.set(0.5)
        phi.track.bass.set('volume', 0.4)
        phi.track.drums.volume = 2
        phi.track.verb.volume = 0
        self.assert_sent(
            ('channel.track.bass.volume', 0.6),
            ('channel.track.bass.volume', 0.5),
            ('channel.track.bass.volume', 0.4),
            ('channel.track.drums.volume', 1.0),
            ('channel.track.verb.volume', 0.0),
        )

    def test_volume_can_be_read(self):
        self.assertEqual(phi.track.bass.volume, 0.8)
        phi.track.bass.volume = 0.6
        self.assertEqual(phi.track.bass.volume, 0.6)

    def test_fade_starts_at_the_fader(self):
        phi.track.bass.fade(0.4, 2)
        phi.track.drums.fade('volume', 0, 1)
        self.fire_due()
        self.assertEqual(
            [(address, round(value, 6)) for address, value in self.sent],
            [
                ('channel.track.bass.volume', 0.6),
                ('channel.track.bass.volume', 0.4),
                ('channel.track.drums.volume', 0.0),
            ],
        )

    def test_the_host_moves_the_fader(self):
        self.sync("phi._sync_volume('track.bass', 0.2)")
        self.assertEqual(phi.track.bass.volume, 0.2)
        phi.track.bass.fade(0.4, 2)
        self.fire_due()
        self.assertEqual(
            [round(value, 6) for _, value in self.sent], [0.3, 0.4])
        # An edit of something else leaves the fader where it is.
        self.sync("phi._sync_track('track.bass', 'track', 0.8, [], {})")
        self.assertEqual(phi.track.bass.volume, 0.4)

    def test_the_host_moves_the_fader_of_a_track_that_is_gone(self):
        self.sync("phi._sync_volume('track.gone', 0.2)")
        self.assertNotIn('gone', phi.track)

    def test_the_host_does_not_stop_a_fade(self):
        phi.track.bass.fade(0.4, 2)
        self.sync("phi._sync_volume('track.bass', 0.1)")
        self.fire_due()
        self.assertEqual(
            [round(value, 6) for _, value in self.sent], [0.6, 0.4])
        self.assertEqual(phi.track.bass.volume, 0.4)

    def test_volume_stays_until_a_fade_moves_it(self):
        phi.track.bass.fade(0.4, 2)
        self.assertEqual(phi.track.bass.volume, 0.8)

    def test_there_is_nothing_else_to_set(self):
        self.assert_raises(
            AttributeError, "'pan'", lambda: phi.track.bass.set('pan', 1))
        self.assert_raises(
            AttributeError, "'pan'", lambda: phi.track.bass.fade('pan', 1, 4))
        with self.assertRaises(AttributeError):
            phi.track.bass.pan = 1
        with self.assertRaises(AttributeError):
            phi.track.bass.filter = 1
        with self.assertRaises(TypeError):
            phi.track.volume = 1
        self.assert_sent()


class DeviceTest(TrackTestCase):
    def test_set_a_parameter(self):
        phi.track.bass.filter.cutoff = 800
        phi.track.bass.filter.set('cutoff', 900)
        phi.track.bass.filter.active = False
        phi.track.drums.comp.ratio = 2
        self.assert_sent(
            ('phi.ctl.track.bass.filter.cutoff', 800.0),
            ('phi.ctl.track.bass.filter.cutoff', 900.0),
            ('phi.ctl.track.bass.filter.active', 0.0),
            ('phi.ctl.track.drums.comp.ratio', 2.0),
        )

    def test_read_a_parameter(self):
        self.assertEqual(phi.track.bass.filter.cutoff, 1000.0)
        phi.track.bass.filter.cutoff = 800
        self.assertEqual(phi.track.bass.filter.cutoff, 800.0)

    def test_fade_starts_at_the_current_value(self):
        phi.track.bass.filter.fade('cutoff', 500, 2)
        self.fire_due()
        self.assert_sent(
            ('phi.ctl.track.bass.filter.cutoff', 750.0),
            ('phi.ctl.track.bass.filter.cutoff', 500.0),
        )
        with self.assertRaises(ValueError):
            phi.track.bass.filter.fade('cutoff', 500, 0)

    def test_an_unknown_parameter_says_what_there_is(self):
        filter = phi.track.bass.filter
        self.assert_raises(
            AttributeError, 'It has: active, cutoff', lambda: filter.cutof)
        self.assert_raises(
            AttributeError, "'cutof'", lambda: filter.set('cutof', 1))
        self.assert_raises(
            AttributeError, "'cutof'", lambda: filter.fade('cutof', 1, 2))
        with self.assertRaises(AttributeError):
            filter.cutof = 800
        self.assert_sent()

    def test_old_verbs_do_not_hide_a_device(self):
        # A loop device is called ``loop`` unless it is renamed.
        phi.track.bass.loop.length = 2
        self.assert_sent(('phi.ctl.track.bass.loop.length', 2.0))


class LookupTest(TrackTestCase):
    def test_an_unknown_name_says_what_there_is(self):
        self.assert_raises(
            AttributeError, 'It has: bass, drums, verb', lambda: phi.track.bas)
        self.assert_raises(
            AttributeError,
            'It has: filter, loop, volume',
            lambda: phi.track.bass.filtre,
        )

    def test_a_removed_track_or_device_says_so(self):
        bass = phi.track.bass
        filter = bass.filter
        self.sync("phi._sync_track('track.bass', 'track', 0.8, [], {})")
        self.assert_raises(
            AttributeError, 'no longer', lambda: filter.set('cutoff', 1))
        self.sync("phi._sync_delete('track.bass')")
        self.assert_raises(AttributeError, 'no longer', bass.stop)

    def test_an_undone_delete_brings_held_references_back(self):
        bass = phi.track.bass
        filter = bass.filter
        self.sync("phi._sync_delete('track.bass')")
        self.sync("phi._sync_create('track.bass')")
        self.sync(BASS)
        bass.stop()
        filter.cutoff = 800
        self.assertEqual(len(self.sent), 2)

    def test_dir_lists_the_project_and_the_verbs(self):
        self.assertEqual(
            dir(phi.track), ['bass', 'drums', 'stop', 'verb'])
        self.assertEqual(
            dir(phi.track.bass),
            sorted([*phi._TRACK_VERBS, 'volume', 'filter', 'loop']),
        )
        self.assertEqual(
            dir(phi.track.drums),
            ['comp', 'fade', 'kick', 'set', 'stop', 'volume'],
        )
        self.assertEqual(dir(phi.track.verb), ['fade', 'set', 'volume'])
        self.assertEqual(
            dir(phi.track.bass.filter), ['active', 'cutoff', 'fade', 'set'])

    def test_iterate_and_test_membership(self):
        self.assertEqual(len(phi.track.drums), 1)
        for child in phi.track.drums:
            child.stop()
        self.assert_sent(('phi.ctl.track.drums.kick.stop', 1))
        self.assertIn('filter', phi.track.bass)
        self.assertIn('cutoff', phi.track.bass.filter)
        self.assertNotIn('kick', phi.track)
        self.assertTrue(phi.track.bass)

    def test_dunder_lookups_do_not_break(self):
        with self.assertRaises(AttributeError):
            _ = phi.track.bass.__deepcopy__
        with self.assertRaises(AttributeError):
            _ = phi.track.bass.filter.__deepcopy__
        self.assertEqual(repr(phi.track.bass), '<phi track:track.bass>')
        self.assertEqual(
            repr(phi.track.bass.filter), '<phi device:track.bass.filter>')

    def test_every_public_name_is_in_the_tables(self):
        # The host reserves what is in the tables, so nothing else may be public.
        def public(cls):
            return {name for name in vars(cls) if not name.startswith('_')}

        self.assertEqual(
            public(phi._TrackProxy),
            {*phi._TRACK_VERBS, *phi._TRACK_PROPERTIES},
        )
        self.assertEqual(public(phi._DeviceProxy), set(phi._DEVICE_VERBS))
        for table in (
            phi._TRACK_ROOT_VERBS, phi._GROUP_VERBS, phi._RETURN_VERBS,
        ):
            self.assertLessEqual(set(table), set(phi._TRACK_VERBS))


class RenameTest(TrackTestCase):
    """Held references follow the project (design §3)."""

    def test_a_renamed_track(self):
        bass = phi.track.bass
        filter = bass.filter
        self.sync("phi._sync_rename('track.bass', 'track.low')")
        bass.volume = 0.6
        filter.cutoff = 800
        bass.stop()
        self.assert_sent(
            ('channel.track.low.volume', 0.6),
            ('phi.ctl.track.low.filter.cutoff', 800.0),
            ('phi.ctl.track.low.stop', 1),
        )

    def test_a_track_moved_into_a_group(self):
        filter = phi.track.bass.filter
        self.sync("phi._sync_regroup('track.bass', 'track.drums.bass')")
        filter.cutoff = 800
        self.assert_sent(('phi.ctl.track.drums.bass.filter.cutoff', 800.0))

    def test_a_renamed_clip(self):
        intro = phi.clip.intro
        self.sync("phi._sync_rename('clip.intro', 'clip.opening')")
        phi.track.bass.play(intro)
        self.assert_sent(('phi.ctl.track.bass.play', 'clip.opening'))

    def test_a_renamed_device(self):
        filter = phi.track.bass.filter
        self.sync("phi._sync_track('track.bass', 'track', 0.8, [], "
                  "{'tone': {'active': 1.0, 'cutoff': 1000.0}}, "
                  "{'filter': 'tone'})")
        filter.cutoff = 800
        self.assert_sent(('phi.ctl.track.bass.tone.cutoff', 800.0))
        self.assertNotIn('filter', phi.track.bass)

    def test_two_devices_that_swap_names(self):
        self.sync("phi._sync_track('track.bass', 'track', 1.0, [], "
                  "{'a': {'x': 1.0}, 'b': {'y': 1.0}})")
        a, b = phi.track.bass.a, phi.track.bass.b
        self.sync("phi._sync_track('track.bass', 'track', 1.0, [], "
                  "{'b': {'x': 1.0}, 'a': {'y': 1.0}}, "
                  "{'a': 'b', 'b': 'a'})")
        self.assertIn('x', a)
        self.assertIn('y', b)

    def test_a_fade_goes_on_under_the_new_name(self):
        phi.track.bass.filter.fade('cutoff', 500, 1)
        self.sync("phi._sync_rename('track.bass', 'track.low')")
        self.fire_due()
        self.assert_sent(('phi.ctl.track.low.filter.cutoff', 500.0))

    def test_a_value_from_code_holds_until_the_project_changes_it(self):
        bass = phi.track.bass
        bass.volume = 0.3
        bass.filter.cutoff = 800
        self.sync("phi._sync_track('track.bass', 'track', 0.8, [], "
                  "{'filter': {'active': 0.0, 'cutoff': 1000.0}})")
        self.assertEqual(bass.volume, 0.3)
        self.assertEqual(bass.filter.cutoff, 800.0)
        self.assertEqual(bass.filter.active, 0.0)
        self.sync("phi._sync_track('track.bass', 'track', 0.7, [], "
                  "{'filter': {'active': 0.0, 'cutoff': 1200.0}})")
        self.assertEqual(bass.volume, 0.7)
        self.assertEqual(bass.filter.cutoff, 1200.0)

    def test_another_project_does_not_get_the_values_of_the_last(self):
        bass = phi.track.bass
        bass.volume = 0.3
        bass.filter.cutoff = 800
        self.sync("phi._sync_replace(['track.bass'])")
        self.sync(BASS)
        self.assertEqual(bass.volume, 0.8)
        self.assertEqual(bass.filter.cutoff, 1000.0)

    def test_held_references_survive_a_full_sync(self):
        filter = phi.track.bass.filter
        self.sync("phi._sync_replace(['track.bass'])")
        self.sync(BASS)
        filter.cutoff = 800
        self.assert_sent(('phi.ctl.track.bass.filter.cutoff', 800.0))


if __name__ == '__main__':
    unittest.main()
