from unittest import TestCase
from unittest.mock import patch

from .recitation_service import (
    RecitationUnavailable, _indexed_verses, detect_recitation, find_verse_candidates, get_passage, VerseNotFound,
)
from .test_recitation_service import SERVICE, wav_fixture


def verse(surah, ayah, arabic):
    # Synthetic fixtures are not Quranic quotations.
    return {"surah": surah, "ayah": ayah, "reference": f"Quran {surah}:{ayah}",
            "arabic": arabic, "excerpt": "Fixture excerpt"}


class DetectionTests(TestCase):
    def test_normalized_exact_match_precedes_near_match(self):
        exact = verse(1, 1, "كِتَابٌ عِلْمٌ نُورٌ قَلَمٌ")
        near = verse(2, 1, "كتاب علم نور بيت")
        matches, more = find_verse_candidates("كتاب علم نور قلم", [near, exact])
        self.assertEqual(matches, [exact])
        self.assertFalse(more)

    def test_identical_verses_are_not_disambiguated_arbitrarily(self):
        records = [verse(8, n, "كتاب علم") for n in range(7, 0, -1)]
        matches, more = find_verse_candidates("كتاب علم", records)
        self.assertEqual([v["ayah"] for v in matches], [1, 2, 3, 4, 5])
        self.assertTrue(more)

    def test_near_complete_verse_is_suggested(self):
        likely = verse(2, 2, "كتاب علم نور قلم")
        matches, more = find_verse_candidates("كتاب علم نور بيت", [likely])
        self.assertEqual(matches, [likely])
        self.assertFalse(more)

    def test_partial_and_unrelated_transcripts_are_not_guessed(self):
        reference = verse(2, 2, "كتاب علم نور قلم بيت")
        for transcript in ("كتاب علم", "قلم بيت", "شمس قمر", "No speech"):
            with self.subTest(transcript=transcript):
                self.assertEqual(find_verse_candidates(transcript, [reference]), ([], False))

    def test_contiguous_ayahs_match_even_if_index_is_unsorted(self):
        records = [verse(2, 2, "نور قلم"), verse(2, 1, "كتاب علم")]
        matches, more = find_verse_candidates("كتاب علم نور قلم", records)
        self.assertFalse(more)
        self.assertEqual(len(matches), 1)
        self.assertEqual(matches[0]["reference"], "Quran 2:1-2")
        self.assertEqual(matches[0]["end_ayah"], 2)
        self.assertEqual(matches[0]["arabic"], "كتاب علم نور قلم")

    def test_no_cross_chapter_or_gapped_passage_match(self):
        for records in ([verse(2, 1, "كتاب علم"), verse(2, 3, "نور قلم")],
                        [verse(2, 1, "كتاب علم"), verse(3, 1, "نور قلم")]):
            self.assertEqual(find_verse_candidates("كتاب علم نور قلم", records), ([], False))

    def test_partial_or_reversed_range_is_not_guessed(self):
        records = [verse(2, 1, "كتاب علم"), verse(2, 2, "نور قلم")]
        for transcript in ("كتاب علم نور", "نور قلم كتاب علم"):
            self.assertEqual(find_verse_candidates(transcript, records), ([], False))

    def test_passage_limit_allows_ten_ayahs_but_not_eleven(self):
        records = [verse(2, n, "علم") for n in range(1, 12)]
        matches, _ = find_verse_candidates("علم " * 10, records)
        self.assertEqual([v["end_ayah"] for v in matches], [10, 11])
        self.assertEqual(find_verse_candidates("علم " * 11, records), ([], False))

    @patch(f"{SERVICE}.get_verse")
    def test_confirmation_reconstructs_from_exact_index_ayahs(self, lookup):
        lookup.side_effect = lambda surah, ayah: verse(surah, ayah, "كتاب")
        self.assertEqual(get_passage(2, 1, 3)["reference"], "Quran 2:1-3")
        self.assertEqual([call.args for call in lookup.call_args_list], [(2, 1), (2, 2), (2, 3)])
        with self.assertRaises(VerseNotFound):
            get_passage(2, 1, 11)

    @patch(f"{SERVICE}._collection")
    def test_index_only_yields_valid_quran_references_in_pages(self, collection):
        collection.return_value.get.side_effect = [
            {"ids": ["1:1", "bad"], "documents": ["Fixture", "Fixture"],
             "metadatas": [
                 {"source": "Quran", "surah_number": 1, "ayah_number": "1",
                  "arabic_text": "كتاب علم"},
                 {"source": "Hadith"},
             ]},
            {"ids": ["2:2"], "documents": ["Fixture"],
             "metadatas": [{"source": "Quran", "surah_number": 2, "ayah_number": 2,
                            "arabic_text": "نور قلم"}]},
        ]
        with patch(f"{SERVICE}.INDEX_PAGE_SIZE", 2):
            records = list(_indexed_verses())
        self.assertEqual([v["reference"] for v in records], ["Quran 1:1", "Quran 2:2"])
        calls = collection.return_value.get.call_args_list
        self.assertEqual([call.kwargs["offset"] for call in calls], [0, 2])
        self.assertTrue(all(call.kwargs["where"] == {"source": "Quran"} for call in calls))

    @patch(f"{SERVICE}._collection")
    def test_empty_index_is_unavailable(self, collection):
        collection.return_value.get.return_value = {"ids": [], "documents": [], "metadatas": []}
        with self.assertRaises(RecitationUnavailable):
            list(_indexed_verses())

    @patch(f"{SERVICE}._indexed_verses", return_value=[verse(1, 1, "كتاب علم")])
    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم")
    def test_detection_transcribes_once_without_feedback(self, provider, index):
        result = detect_recitation(wav_fixture())
        self.assertEqual(result["status"], "matches")
        self.assertNotIn("word_match_percent", result)
        self.assertNotIn("words", result)
        provider.assert_called_once_with(wav_fixture())
        index.assert_called_once()

    @patch(f"{SERVICE}._indexed_verses")
    @patch(f"{SERVICE}.transcribe", return_value="")
    def test_no_transcript_does_not_query_index(self, provider, index):
        result = detect_recitation(wav_fixture())
        self.assertEqual(result["status"], "no_transcript")
        self.assertEqual(result["candidates"], [])
        index.assert_not_called()

    @patch(f"{SERVICE}._indexed_verses", return_value=[verse(1, 1, "كتاب علم")])
    @patch(f"{SERVICE}.transcribe", return_value="نور قلم")
    def test_no_match_is_explicit(self, provider, index):
        result = detect_recitation(wav_fixture())
        self.assertEqual(result["status"], "no_match")
        self.assertFalse(result["more_candidates"])
        self.assertEqual(result["candidates"], [])

    @patch(f"{SERVICE}._indexed_verses")
    @patch(f"{SERVICE}.transcribe")
    def test_caption_only_and_non_arabic_transcripts_skip_index(self, provider, index):
        for caption in ("اشتركوا في القناة", "اِشْتَرِكُوا فِي الْقَنَاةِ!",
                        "ترجمة نانسي قنقر", "شكراً على المشاهدة", "No speech"):
            with self.subTest(caption=caption):
                provider.return_value = caption
                result = detect_recitation(wav_fixture())
                self.assertEqual(result["status"], "no_transcript")
                self.assertEqual(result["transcript"], "")
                self.assertEqual(result["candidates"], [])
        index.assert_not_called()

    @patch(f"{SERVICE}._indexed_verses", return_value=[])
    @patch(f"{SERVICE}.transcribe", return_value="كتاب علم اشتركوا في القناة")
    def test_caption_substring_does_not_erase_other_recognized_words(self, provider, index):
        result = detect_recitation(wav_fixture())
        self.assertEqual(result["status"], "no_match")
        self.assertEqual(result["transcript"], "كتاب علم اشتركوا في القناة")
        index.assert_called_once()
