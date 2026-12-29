"""A small JSON Schema validator (a 2020-12 subset) and a safe argument coercion.

It covers the keywords this server's own schemas use: type (one or a list), properties, required,
additionalProperties (false or a schema), items, enum, const, minimum, maximum, minLength, maxLength, pattern,
minItems, maxItems and anyOf. Annotation keywords (title, description, default) are ignored.

coerce() turns text such as "14" or "true", and whole floats such as 14.0, into the integer, number or boolean the
schema asks for. Small local models often send numbers as text; the value must still pass validation afterwards.
"""
import json
import re

MAX_JSON_TEXT = 64 * 1024
_TYPE_WORDS = {
    'null': 'null', 'boolean': 'true or false', 'integer': 'a whole number', 'number': 'a number',
    'string': 'text', 'array': 'a list', 'object': 'an object',
}
_INT_TEXT = re.compile(r'^[+-]?\d{1,15}$')
_NUMBER_TEXT = re.compile(r'^[+-]?(?:\d{1,15}(?:\.\d{0,9})?|\.\d{1,9})$')


def is_type(value, name):
    if name == 'null':
        return value is None
    if name == 'boolean':
        return isinstance(value, bool)
    if name == 'integer':
        if isinstance(value, bool):
            return False
        return isinstance(value, int) or (isinstance(value, float) and value.is_integer())
    if name == 'number':
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    if name == 'string':
        return isinstance(value, str)
    if name == 'array':
        return isinstance(value, list)
    if name == 'object':
        return isinstance(value, dict)
    return False


def _names(schema):
    kind = schema.get('type')
    if isinstance(kind, list):
        return kind
    return [kind] if kind else []


def _join(path, key):
    if isinstance(key, int):
        return '%s[%d]' % (path, key)
    return '%s.%s' % (path, key) if path else key


def _where(path):
    return path or 'the value'


def _show(value):
    text = repr(value) if not isinstance(value, str) else '"%s"' % value
    return text if len(text) <= 40 else text[:37] + '...'


def validate(value, schema, path='', shallow=(), limit=20):
    """Return a list of readable problems (empty when `value` conforms). `shallow` names top-level properties
    whose contents are checked elsewhere (only their type is checked here)."""
    errors = []
    _check(value, schema, path, errors, tuple(shallow), limit)
    return errors


def _check(value, schema, path, errors, shallow, limit):
    if len(errors) >= limit or not isinstance(schema, dict):
        return
    names = _names(schema)
    if names and not any(is_type(value, n) for n in names):
        errors.append('%s must be %s' % (_where(path), ' or '.join(_TYPE_WORDS.get(n, n) for n in names)))
        return
    if 'const' in schema and value != schema['const']:
        errors.append('%s must be %s' % (_where(path), _show(schema['const'])))
    if 'enum' in schema and not any(value == option and type(value) is type(option) for option in schema['enum']):
        errors.append('%s must be one of: %s' % (_where(path), ', '.join(_show(o) for o in schema['enum'])))
    if isinstance(value, str):
        low, high = schema.get('minLength'), schema.get('maxLength')
        if low is not None and len(value) < low:
            errors.append('%s must be at least %d characters' % (_where(path), low))
        if high is not None and len(value) > high:
            errors.append('%s must be at most %d characters' % (_where(path), high))
        pattern = schema.get('pattern')
        if pattern and not re.search(pattern, value):
            errors.append('%s has the wrong format (%s)' % (_where(path), _show(value)))
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        low, high = schema.get('minimum'), schema.get('maximum')
        if (low is not None and value < low) or (high is not None and value > high):
            if low is not None and high is not None:
                errors.append('%s must be from %s to %s (got %s)' % (_where(path), low, high, _show(value)))
            elif low is not None:
                errors.append('%s must be at least %s (got %s)' % (_where(path), low, _show(value)))
            else:
                errors.append('%s must be at most %s (got %s)' % (_where(path), high, _show(value)))
    if isinstance(value, list):
        low, high = schema.get('minItems'), schema.get('maxItems')
        if low is not None and len(value) < low:
            errors.append('%s needs at least %d entries' % (_where(path), low))
        if high is not None and len(value) > high:
            errors.append('%s allows at most %d entries' % (_where(path), high))
        items = schema.get('items')
        if isinstance(items, dict):
            for index, item in enumerate(value):
                _check(item, items, _join(path, index), errors, (), limit)
    if isinstance(value, dict):
        props = schema.get('properties') or {}
        for key in schema.get('required') or []:
            if key not in value:
                errors.append('%s is required' % _join(path, key))
        extra = schema.get('additionalProperties', True)
        for key, item in value.items():
            if key in props:
                if not path and key in shallow:
                    sub = props[key]
                    sub_names = _names(sub)
                    if sub_names and not any(is_type(item, n) for n in sub_names):
                        errors.append('%s must be %s' % (key, ' or '.join(_TYPE_WORDS.get(n, n) for n in sub_names)))
                else:
                    _check(item, props[key], _join(path, key), errors, (), limit)
            elif extra is False:
                errors.append('%s is not an allowed field' % _join(path, str(key)[:40]))
            elif isinstance(extra, dict):
                _check(item, extra, _join(path, key), errors, (), limit)
    options = schema.get('anyOf')
    if isinstance(options, list) and options:
        if not any(not validate(value, option, path) for option in options):
            errors.append('%s does not match any allowed shape' % _where(path))
    del errors[limit:]


def coerce(value, schema):
    """Copy of `value` with text numbers/booleans and whole floats converted where the schema asks for them. An
    object or list sent as JSON text (a common habit of small models) is decoded first."""
    if not isinstance(schema, dict):
        return value
    names = _names(schema)
    if isinstance(value, str) and ('object' in names or 'array' in names) and 'string' not in names \
            and len(value) <= MAX_JSON_TEXT and value.strip()[:1] in ('{', '['):
        try:
            decoded = json.loads(value)
        except (ValueError, RecursionError):
            decoded = None
        if (isinstance(decoded, dict) and 'object' in names) or (isinstance(decoded, list) and 'array' in names):
            value = decoded
    if isinstance(value, dict) and 'object' in names:
        props = schema.get('properties') or {}
        return {k: (coerce(v, props[k]) if k in props else v) for k, v in value.items()}
    if isinstance(value, list) and 'array' in names:
        items = schema.get('items')
        return [coerce(v, items) for v in value] if isinstance(items, dict) else list(value)
    if 'integer' in names and not isinstance(value, bool):
        if isinstance(value, float) and value.is_integer() and abs(value) < 1e15:
            return int(value)
        if isinstance(value, str) and _INT_TEXT.match(value.strip()):
            return int(value.strip())
    if 'number' in names and isinstance(value, str) and _NUMBER_TEXT.match(value.strip()):
        return float(value.strip())
    if 'boolean' in names and isinstance(value, str) and value.strip().lower() in ('true', 'false'):
        return value.strip().lower() == 'true'
    return value
