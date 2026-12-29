"""The small JSON Schema validator and the argument coercion."""
import json
import unittest

from tests import support  # noqa: F401
from workout_mcp.schema import coerce, validate

SCHEMA = {
    'type': 'object', 'additionalProperties': False, 'required': ['name'],
    'properties': {
        'name': {'type': 'string', 'minLength': 2, 'maxLength': 5, 'pattern': '^[a-z]+$'},
        'count': {'type': 'integer', 'minimum': 1, 'maximum': 3},
        'ratio': {'type': 'number'},
        'flag': {'type': 'boolean'},
        'kind': {'enum': ['a', 'b', 1]},
        'tags': {'type': 'array', 'minItems': 1, 'maxItems': 2, 'items': {'type': 'string'}},
        'maybe': {'type': ['string', 'null']},
        'nested': {'type': 'object', 'additionalProperties': {'type': 'integer'}},
        'either': {'anyOf': [{'type': 'string'}, {'type': 'integer'}]},
        'blob': {'type': 'object', 'properties': {'x': {'type': 'integer'}}, 'additionalProperties': False},
    },
}


class Validate(unittest.TestCase):
    def test_valid(self):
        self.assertEqual(validate({'name': 'abc', 'count': 2, 'ratio': 1, 'flag': False, 'kind': 1,
                                   'tags': ['t'], 'maybe': None, 'nested': {'k': 1}, 'either': 3}, SCHEMA), [])

    def test_problems_are_path_labelled(self):
        problems = validate({'name': 'A', 'count': 9, 'flag': 1, 'kind': True, 'tags': [], 'extra': 1,
                             'nested': {'k': 'x'}, 'either': 1.5, 'maybe': 2}, SCHEMA)
        joined = ' | '.join(problems)
        for expected in ('name must be at least 2 characters', 'name has the wrong format',
                         'count must be from 1 to 3 (got 9)', 'flag must be true or false', 'kind must be one of',
                         'tags needs at least 1 entries', 'extra is not an allowed field', 'nested.k must be a whole',
                         'either does not match', 'maybe must be text or null'):
            self.assertIn(expected, joined)
        self.assertIn('name is required', validate({}, SCHEMA))
        self.assertIn('tags[1] must be text', validate({'name': 'ab', 'tags': ['a', 2]}, SCHEMA))

    def test_booleans_are_not_numbers(self):
        self.assertTrue(validate({'name': 'ab', 'count': True}, SCHEMA))
        self.assertEqual(validate({'name': 'ab', 'count': 2.0}, SCHEMA), [])

    def test_shallow_properties(self):
        self.assertEqual(validate({'name': 'ab', 'blob': {'x': 'not checked here'}}, SCHEMA, shallow=('blob',)), [])
        self.assertEqual(validate({'name': 'ab', 'blob': 'text'}, SCHEMA, shallow=('blob',)), ['blob must be an object'])

    def test_limit(self):
        many = {'type': 'array', 'items': {'type': 'integer'}}
        self.assertEqual(len(validate(['x'] * 50, many, limit=5)), 5)


class Coerce(unittest.TestCase):
    def test_text_numbers_and_booleans(self):
        out = coerce({'name': 'ab', 'count': '2', 'ratio': '1.5', 'flag': 'true', 'other': '3'}, SCHEMA)
        self.assertEqual(out, {'name': 'ab', 'count': 2, 'ratio': 1.5, 'flag': True, 'other': '3'})
        self.assertEqual(coerce({'count': 3.0}, SCHEMA)['count'], 3)
        self.assertEqual(coerce({'count': 2.5}, SCHEMA)['count'], 2.5)        # left for validate() to refuse
        self.assertIs(coerce({'count': True}, SCHEMA)['count'], True)
        self.assertEqual(coerce({'count': 'two'}, SCHEMA)['count'], 'two')

    def test_json_text_objects(self):
        blob = coerce({'blob': json.dumps({'x': '4'})}, SCHEMA)['blob']
        self.assertEqual(blob, {'x': 4})
        self.assertEqual(coerce({'tags': '["a", "b"]'}, SCHEMA)['tags'], ['a', 'b'])
        self.assertEqual(coerce({'maybe': '{"a": 1}'}, SCHEMA)['maybe'], '{"a": 1}')    # strings stay strings
        self.assertEqual(coerce({'blob': '{broken'}, SCHEMA)['blob'], '{broken')


if __name__ == '__main__':
    unittest.main()
