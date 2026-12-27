#!/usr/bin/env python3
"""Make sure a build reaches the internal TestFlight group, then add it to the external group and submit it for beta review."""
import argparse, os, time
from asc_client import call

APP, GROUP, EXTERNAL = '6851891837', 'Snowbelly Internal', 'Beta'
OWNER = os.environ.get('TESTFLIGHT_TESTER_ID')      # who to add to an empty group; kept in scripts/testflight.local.env

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--build', required=True); p.add_argument('--notes', required=True, help='what to test, shown to testers')
p.add_argument('--wait', type=int, default=45)
a = p.parse_args()
groups = call('GET', f'/v1/apps/{APP}/betaGroups')['data']
group = next((g for g in groups if g['attributes']['name'] == GROUP), None)
if not group:
    group = call('POST', '/v1/betaGroups', {'data': {'type': 'betaGroups',
        'attributes': {'name': GROUP, 'isInternalGroup': True, 'hasAccessToAllBuilds': True},
        'relationships': {'app': {'data': {'type': 'apps', 'id': APP}}}}})['data']
if not group['attributes']['isInternalGroup']:
    raise SystemExit('Refusing: the group is not internal')
path = f"/v1/betaGroups/{group['id']}"
if OWNER and not call('GET', path + '/betaTesters')['data']:
    call('POST', path + '/relationships/betaTesters', {'data': [{'type': 'betaTesters', 'id': OWNER}]})
print('group:', GROUP, '| testers:', len(call('GET', path + '/betaTesters')['data']), flush=True)
end = time.monotonic() + a.wait
while True:
    r = call('GET', '/v1/builds', query={'filter[app]': APP, 'filter[version]': a.build, 'include': 'buildBetaDetail,preReleaseVersion'})
    inc = {(x['type'], x['id']): x['attributes'] for x in r.get('included', [])}
    states = []
    for b in r['data']:
        rel = b['relationships']
        v = inc[('preReleaseVersions', rel['preReleaseVersion']['data']['id'])]
        d = rel['buildBetaDetail']['data']      # missing for a moment after an upload
        states.append((v['platform'], v['version'], b['attributes']['processingState'], inc[('buildBetaDetails', d['id'])]['internalBuildState'] if d else 'NOT_READY'))
    if (len(states) >= 2 and all(s[3] == 'IN_BETA_TESTING' for s in states)) or time.monotonic() > end:
        break
    time.sleep(10)
print(*(states or ['no builds visible yet']), sep='\n')
if not r['data'] or any(s[2] != 'VALID' or s[3] == 'NOT_READY' for s in states):
    raise SystemExit('Not submitted to external testers: still processing. Run this again later.')

outside = next((g for g in groups if g['attributes']['name'] == EXTERNAL and not g['attributes']['isInternalGroup']), None)
if not outside:
    raise SystemExit(f'No external group called {EXTERNAL}')
failed = False
for b, (platform, version, *_) in zip(r['data'], states):
    try:        # safe to run again: each step is skipped once it's done
        for text in call('GET', f"/v1/builds/{b['id']}/betaBuildLocalizations")['data']:
            if text['attributes']['whatsNew'] != a.notes:
                call('PATCH', f"/v1/betaBuildLocalizations/{text['id']}", {'data': {'type': 'betaBuildLocalizations', 'id': text['id'], 'attributes': {'whatsNew': a.notes}}})
        call('POST', f"/v1/betaGroups/{outside['id']}/relationships/builds", {'data': [{'type': 'builds', 'id': b['id']}]})
        detail = lambda: call('GET', f"/v1/builds/{b['id']}/buildBetaDetail")['data']['attributes']['externalBuildState']
        if detail() == 'READY_FOR_BETA_SUBMISSION':
            call('POST', '/v1/betaAppReviewSubmissions', {'data': {'type': 'betaAppReviewSubmissions', 'relationships': {'build': {'data': {'type': 'builds', 'id': b['id']}}}}})
        print('external:', EXTERNAL, platform, version, detail(), flush=True)
    except SystemExit as error:
        failed = True; print('external:', EXTERNAL, platform, version, 'NOT SUBMITTED:', error, flush=True)
raise SystemExit(failed)
