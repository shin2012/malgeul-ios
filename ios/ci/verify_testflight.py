#!/usr/bin/env python3
"""업로드 뒤 App Store Connect를 읽어 처리 상태와 내부 그룹 배포를 확인한다."""
import json
import os
from pathlib import Path
import time
import urllib.parse
import urllib.request
import jwt

kid, issuer = os.environ['ASC_KEY_ID'], os.environ['ASC_ISSUER_ID']
key = Path.home().joinpath('private_keys', f'AuthKey_{kid}.p8').read_text()
base = 'https://api.appstoreconnect.apple.com/v1/'

def api(path, body=None):
    now = int(time.time())
    token = jwt.encode({'iss': issuer, 'iat': now, 'exp': now + 600, 'aud': 'appstoreconnect-v1'}, key, algorithm='ES256', headers={'kid': kid})
    r = urllib.request.Request(base + path, data=json.dumps(body).encode() if body is not None else None,
        headers={'Authorization': f'Bearer {token}', 'Content-Type': 'application/json'})
    with urllib.request.urlopen(r, timeout=60) as f: return json.load(f) if f.status != 204 else {}

def query(resource, params): return resource + '?' + urllib.parse.urlencode(params)

apps = api(query('apps', {'filter[bundleId]': 'kr.b-612.malgeul'}))['data']
assert len(apps) == 1
app_id = apps[0]['id']
build_number = os.environ['GITHUB_RUN_NUMBER']
deadline = time.monotonic() + 1200
while True:
    builds = api(query('builds', {'filter[app]': app_id, 'filter[version]': build_number, 'include': 'preReleaseVersion'}))
    # 같은 실행 번호로 Mac 빌드도 올라가므로 아이폰(IOS) 빌드만 고른다
    ios_pre = {i['id'] for i in builds.get('included', []) if i['type'] == 'preReleaseVersions' and i['attributes'].get('platform') == 'IOS'}
    build = next((b for b in builds['data'] if b['attributes']['version'] == build_number
                  and (b.get('relationships', {}).get('preReleaseVersion', {}).get('data') or {}).get('id') in ios_pre), None)
    state = build['attributes']['processingState'] if build else 'NOT_VISIBLE'
    print('ASC', build_number, state, flush=True)
    if state == 'VALID': break
    if state in ['FAILED', 'INVALID'] or time.monotonic() > deadline: raise RuntimeError('ASC processing: ' + state)
    time.sleep(30)

assert build is not None
internal = [g for g in api(f'apps/{app_id}/betaGroups')['data'] if g['attributes'].get('isInternalGroup')]
verified = []
def in_group(gid):
    # 그룹의 빌드 목록은 여러 쪽으로 나뉘므로(기본 50개) 빌드 쪽에서 그룹을 거꾸로 조회한다
    groups = api(query('betaGroups', {'filter[builds]': build['id'], 'limit': 200}))['data']
    return any(g['id'] == gid for g in groups)

for group in internal:
    for _ in range(10):
        if in_group(group['id']): break
        try:
            api(f"betaGroups/{group['id']}/relationships/builds", {'data': [{'type': 'builds', 'id': build['id']}]})
        except urllib.error.HTTPError as e:
            # 자동 배포 그룹은 직접 추가를 거부(422)하고 애플이 잠시 뒤 스스로 붙인다
            print('GROUP_ADD', group['id'], e.code, e.read()[:300], flush=True)
        time.sleep(30)
    assert in_group(group['id']), '그룹 빌드 연결 확인 실패'
    verified.append(group['id'])

result = {'build': build, 'included': builds.get('included', []), 'sourceRevision': os.environ['GITHUB_SHA'],
          'internalGroupIDs': verified, 'betaDetail': api(f"builds/{build['id']}/buildBetaDetail")['data']}
out = Path(os.environ['RUNNER_TEMP']) / 'verification'
out.mkdir(exist_ok=True)
(out / 'asc-build.json').write_text(json.dumps(result, indent=2))
print('ASC_VERIFIED', json.dumps(result), flush=True)
