import json
from pathlib import Path
import secrets
import time
import urllib.error
import urllib.request

BASE = 'http://127.0.0.1:3000/api/'
CLIENT = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def api(path, body, token=None):
    if token is not None:
        body = {**body, 'i': token}
    request = urllib.request.Request(
        BASE + path, json.dumps(body).encode(), {'Content-Type': 'application/json'}
    )
    try:
        with CLIENT.open(request, timeout=12) as response:
            assert response.status == 200, (path, response.status)
            return json.load(response)
    except urllib.error.HTTPError as error:
        # Do not print requests or responses containing fixture account tokens.
        code = json.load(error).get('error', {}).get('code')
        raise AssertionError((path, error.code, code)) from None


for attempt in range(180):
    try:
        meta = api('meta', {})
        break
    except (OSError, AssertionError, ValueError):
        if attempt == 179:
            raise
        time.sleep(1)
assert meta['version'] == '2026.11.0', meta.get('version')
print('Official Misskey version:', meta['version'], flush=True)


def user(name, token=None):
    return api('admin/accounts/create', {'username': name, 'password': secrets.token_urlsafe(24)}, token)


alice = user('schemaalice')
bob = user('schemabob', alice['token'])
charlie = user('schemacharlie', alice['token'])


def body(label, **fields):
    return {'i': '__KIMIS_TOKEN__', 'text': label, 'visibility': 'public', 'localOnly': False, **fields}


expected = {
    'plain': body('plain'),
    'reply': body('reply', replyId='__KIMIS_NOTE__'),
    'quote': body('quote', renoteId='__KIMIS_NOTE__', cw='Spoilers'),
    'specified': body('specified', visibility='specified', localOnly=True, visibleUserIds=['__KIMIS_RECIPIENT__']),
}
fixture_path = Path('fixtures.json')
fixtures = json.loads(fixture_path.read_text()) if fixture_path.exists() else expected
assert fixtures == expected, 'Swift requests differ from the expected four payloads'
print('Payload source:', 'Kimis Swift HTTP bodies' if fixture_path.exists() else 'schema-only fixtures', flush=True)


def create(label, anchor=None):
    payload = {**fixtures[label], 'i': alice['token']}
    for field in ('replyId', 'renoteId'):
        if field in payload:
            payload[field] = anchor
    if 'visibleUserIds' in payload:
        payload['visibleUserIds'] = [bob['id']]
    note = api('notes/create', payload)['createdNote']
    assert note['id'] and note['text'] == payload['text'], label
    for key in ('visibility', 'localOnly', 'replyId', 'renoteId', 'cw', 'visibleUserIds'):
        assert note.get(key) == payload.get(key), (label, key)
    if 'replyId' in payload:
        assert note['reply']['id'] == anchor
    if 'renoteId' in payload:
        assert note['renote']['id'] == anchor
    print('PASS', label, flush=True)
    return note['id']


anchor = create('plain')
create('reply', anchor)
create('quote', anchor)
private = create('specified')
allowed = api('notes/show', {'noteId': private}, bob['token'])
assert allowed['id'] == private and allowed['text'] == 'specified'
hidden = api('notes/show', {'noteId': private}, charlie['token'])
assert hidden['isHidden'] is True and hidden['text'] is None and 'visibleUserIds' not in hidden
print('PASS specified recipient access and non-recipient redaction', flush=True)
