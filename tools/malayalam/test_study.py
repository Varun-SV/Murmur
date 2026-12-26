"""Run with python -B -m unittest discover -s tools/malayalam."""

import json
import unittest

from compare import count, hybrid, retry
from score import normalize


class StudyTest(unittest.TestCase):
    def test_explicit_clock(self):
        for text, expected in [
            ("ഞാൻ നാളെ ത്രീ പി എം ഫോട്ടോ അയക്കാം", "ഞാൻ നാളെ 3 pm ഫോട്ടോ അയക്കാം"),
            ("നാളെ രാവിലെ ആറുമണിക്ക്", "നാളെ രാവിലെ 6 മണിക്ക്"),
            ("ടെൻഎ എം", "10 am"),
            ("രാത്രി എട്ട് മണിക്ക്.", "രാത്രി 8 മണിക്ക്."),
            ("ഉച്ചയ്ക്ക് മൂന്ന് മണക്ക്", "ഉച്ചയ്ക്ക് 3 മണിക്ക്"),
        ]:
            self.assertEqual(normalize(text), expected)
            self.assertEqual(normalize(expected), expected)

    def test_ambiguous_clock_left_alone(self):
        for text in ["നാളെ", "നാളെ ത്രീ", "നാളെ 13 പി എം", "രാവിലെ 15 മണിക്ക്", "ഫോട്ടോ അയക്കാം"]:
            self.assertEqual(normalize(text), text)

    def test_retry_requires_a_cue_and_keeps_review_status(self):
        first = dict(
            mode="probe",
            suite="test",
            voice="v",
            case="t",
            model="indic1",
            transcript="നാളെ ഫോട്ടോ അയക്കാം",
            items='[{"at":540, "phrase":"നാളെ"}]',
            task="send photo",
            task_retained="1",
            correct_time="0",
            both="0",
            automatic="0",
        )
        alternate = dict(
            first,
            model="rmft",
            transcript="നാളെ 3 pm ഫോട്ടോ അയക്കാം",
            items='[{"at":900,"phrase":"നാളെ 3 pm","status":"pending"}]',
            correct_time="1",
            both="1",
            automatic="1",
        )
        self.assertTrue(retry(first))
        for text in ["ഫോട്ടോ", "നാളെ വേണ്ട", "അവൻ നാളെ", "നാളെ?", "നാളെ എങ്കിൽ"]:
            self.assertFalse(retry(dict(first, transcript=text)))
        # The fixed screening rule can miss an attached conditional suffix.
        # Even when it retries, this must never promote a tentative plan.
        conditional = dict(first, transcript="നാളെ സമയം ഉണ്ടെങ്കിൽ")
        self.assertEqual(hybrid([conditional, alternate])[0]["automatic"], "0")
        self.assertFalse(retry(alternate))
        decision = hybrid([first, alternate])
        self.assertEqual(count(decision)["both"], 1)
        self.assertEqual(count(decision)["auto_ok"], 0)
        self.assertEqual(json.loads(decision[0]["items"])[0]["status"], "review")
        self.assertEqual(
            hybrid([first, dict(alternate, items="[]")])[0]["model"], "indic1"
        )
