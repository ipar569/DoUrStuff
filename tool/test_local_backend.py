"""Guard regression tests; no Docker calls or credentials."""
import json
import unittest
from unittest.mock import patch
from types import SimpleNamespace

from local_backend import CI_SERVICES, check_ci_stack, docker, verify_bindings


class CiStackTests(unittest.TestCase):
    def test_only_the_tested_digests_pass(self):
        lock = {'project_id': 'p', 'images': {s: {'repo_digests': ['x@sha256:' + s]} for s in CI_SERVICES}}

        def answer(digests):
            return lambda *args: json.dumps(
                [{'RepoTags': [], 'RepoDigests': digests}] if args[0] == 'image' else [{'State': {'Running': True}, 'Image': 'i'}])
        every = ['x@sha256:' + s for s in CI_SERVICES]
        with patch('local_backend.docker', side_effect=answer(every)):
            check_ci_stack(lock)
        with patch('local_backend.docker', side_effect=answer(every[:-1])):
            with self.assertRaisesRegex(RuntimeError, 'tested image'):
                check_ci_stack(lock)


class BindingTests(unittest.TestCase):
    def test_missing_changed_or_public_bindings_fail(self):
        expected = {'5432/tcp': [{'HostIp': '127.0.0.1', 'HostPort': '54322'}]}
        for actual in ({}, {'5432/tcp': None},
                       {'5432/tcp': [{'HostIp': '127.0.0.1', 'HostPort': '54323'}]},
                       {'5432/tcp': [{'HostIp': '0.0.0.0', 'HostPort': '54322'}]}):
            with self.subTest(actual=actual), self.assertRaises(RuntimeError):
                verify_bindings({'HostConfig': {'PortBindings': expected},
                                 'NetworkSettings': {'Ports': actual}})

    def test_exact_and_internal_only_bindings_pass(self):
        for ports in ({}, {'3000/tcp': None},
                      {'5432/tcp': [{'HostIp': '127.0.0.1', 'HostPort': '54322'}]}):
            verify_bindings({'HostConfig': {'PortBindings': ports},
                             'NetworkSettings': {'Ports': ports}})

    def test_only_start_error_is_exposed(self):
        with patch('local_backend.subprocess.run', return_value=SimpleNamespace(
                returncode=1, stderr='binding denied', stdout='private output')):
            with self.assertRaisesRegex(RuntimeError, 'binding denied'):
                docker('start', 'synthetic')
            with self.assertRaisesRegex(RuntimeError, r'^Docker inspect failed \(exit 1\)$'):
                docker('inspect', 'synthetic')


if __name__ == '__main__':
    unittest.main()
