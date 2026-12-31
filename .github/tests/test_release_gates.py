"""Local workflow graph regression checks (Python + PyYAML).

Exercise failed-job propagation, model-only trigger admission, and enforcement
that retired Vercel/ngrok deployment paths stay disabled.
Run: python -m unittest .github/tests/test_release_gates.py -v
"""
import fnmatch
import json
from pathlib import Path
import unittest

import yaml

ROOT = Path(__file__).resolve().parents[2]


def workflow(name):
    return yaml.safe_load((ROOT / '.github/workflows' / name).read_text(encoding='utf-8'))


def ancestors(jobs, job):
    needs = jobs[job].get('needs', [])
    if isinstance(needs, str):
        needs = [needs]
    result = set(needs)
    for dependency in needs:
        result.update(ancestors(jobs, dependency))
    return result


class ReleaseGates(unittest.TestCase):
    def test_failed_cpu_gate_blocks_every_deployment_and_publication(self):
        for name, targets in (
            ('release.yml', ['raspi', 'publish', 'publish-apk-web']),
            ('web-next.yml', ['deploy-pi']),
        ):
            jobs = workflow(name)['jobs']
            for target in targets:
                with self.subTest(workflow=name, target=target):
                    cpu_gates = {job for job, config in jobs.items()
                                 if config.get('uses') == './.github/workflows/model-cpu.yml'}
                    failed_jobs = cpu_gates or {'missing-cpu-gate'}
                    self.assertTrue(ancestors(jobs, target) & failed_jobs,
                                    f'{name}/{target} can run after CPU tests fail')

    def test_model_only_push_runs_next_verification_on_release_branches(self):
        config = workflow('web-next.yml')
        # PyYAML uses YAML 1.1 where the unquoted GitHub key "on" is boolean.
        trigger = config.get('on', config.get(True))['push']
        for branch in ('develop', 'staging', 'main'):
            with self.subTest(branch=branch):
                branch_matches = any(fnmatch.fnmatchcase(branch, p) for p in trigger['branches'])
                paths = trigger.get('paths')
                path_matches = paths is None or any(fnmatch.fnmatchcase(
                    'deepct-model-server/app/uploads.py', p) for p in paths)
                self.assertTrue(branch_matches and path_matches,
                                f'model-only {branch} push skips Next checks/deployment gates')

    def test_vercel_and_ngrok_deployments_are_disabled(self):
        for name in ('release.yml', 'web-next.yml'):
            raw = (ROOT / '.github/workflows' / name).read_text(encoding='utf-8').lower()
            jobs = workflow(name)['jobs']
            self.assertNotIn('vercel', jobs, f'{name} still defines a vercel job')
            self.assertNotIn('vercel@', raw, f'{name} still invokes vercel CLI')
            self.assertNotIn('--only deepct-ngrok', raw, f'{name} still starts deepct-ngrok')

        ecosystem = (ROOT / 'be/deploy/pm2/ecosystem.config.cjs').read_text(encoding='utf-8')
        self.assertNotIn('deepct-ngrok', ecosystem, 'PM2 ecosystem still defines deepct-ngrok')
        self.assertFalse((ROOT / 'fe/vercel-build.sh').exists(), 'Retired fe/vercel-build.sh still exists')

        for rel in ('vercel.json', 'fe/vercel.json', 'fe_web/vercel.json'):
            cfg = json.loads((ROOT / rel).read_text(encoding='utf-8'))
            self.assertIs(cfg.get('git', {}).get('deploymentEnabled'), False,
                          f'{rel} must disable Vercel git deployments')


if __name__ == '__main__':
    unittest.main()
