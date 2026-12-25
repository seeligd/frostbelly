#!/usr/bin/env python3
"""Ensure the owner-only internal TestFlight group exists, then report the state of a build."""
import argparse, time
from asc_client import call

APP, GROUP = '6851891837', 'Snowbelly Internal'
OWNER = 'removed'

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--build', required=True); p.add_argument('--wait', type=int, default=45)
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
if not call('GET', path + '/betaTesters')['data']:
    call('POST', path + '/relationships/betaTesters', {'data': [{'type': 'betaTesters', 'id': OWNER}]})
testers = [t['id'] for t in call('GET', path + '/betaTesters')['data']]
print('group:', GROUP, '| owner only:', testers == [OWNER], flush=True)
end = time.monotonic() + a.wait
while True:
    r = call('GET', '/v1/builds', query={'filter[app]': APP, 'filter[version]': a.build, 'include': 'buildBetaDetail,preReleaseVersion'})
    inc = {(x['type'], x['id']): x['attributes'] for x in r.get('included', [])}
    states = []
    for b in r['data']:
        rel = b['relationships']
        v = inc[('preReleaseVersions', rel['preReleaseVersion']['data']['id'])]
        d = inc[('buildBetaDetails', rel['buildBetaDetail']['data']['id'])]
        states.append((v['platform'], v['version'], b['attributes']['processingState'], d['internalBuildState']))
    if (len(states) >= 2 and all(s[3] == 'IN_BETA_TESTING' for s in states)) or time.monotonic() > end:
        break
    time.sleep(10)
print(*(states or ['no builds visible yet']), sep='\n')
