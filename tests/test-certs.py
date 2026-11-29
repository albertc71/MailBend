#!/usr/bin/env python3
"""Check the fixtures generated for loopback TLS tests."""
from pathlib import Path
import subprocess
import tempfile
import unittest

GENERATOR = Path(__file__).with_name('gen-test-certs.sh')


class CertificateFixtures(unittest.TestCase):
    def generate(self, *args):
        work = tempfile.TemporaryDirectory(prefix='mailbend-certs-')
        self.addCleanup(work.cleanup)
        subprocess.run(['sh', GENERATOR, work.name, *args], check=True, timeout=30)
        return Path(work.name)

    def verify(self, work, leaf, hostname, *options):
        return subprocess.run(
            ['openssl', 'verify', *options, '-CAfile', work / 'ca.pem',
             '-verify_hostname', hostname, work / leaf],
            text=True, capture_output=True, timeout=5,
        )

    def test_server_only_certificates_are_minimal_and_verified(self):
        work = self.generate('--server-only')
        self.assertEqual({path.name for path in work.iterdir()},
                         {'ca.pem', 'server.pem', 'server-key.pem'})
        verified = self.verify(work, 'server.pem', 'localhost')
        self.assertEqual(verified.returncode, 0, verified.stderr)
        rejected = self.verify(work, 'server.pem', 'other.example.test')
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn('hostname mismatch', rejected.stderr)

    def test_expired_fixture_has_valid_order_but_is_expired(self):
        work = self.generate()
        dates = subprocess.run(
            ['openssl', 'x509', '-in', work / 'expired.pem', '-noout', '-dates'],
            check=True, text=True, capture_output=True, timeout=5,
        ).stdout.splitlines()
        self.assertEqual(dates, ['notBefore=Jan  1 00:00:00 2000 GMT',
                                 'notAfter=Jan  2 00:00:00 2000 GMT'])
        verified = self.verify(work, 'expired.pem', 'localhost', '-no_check_time')
        self.assertEqual(verified.returncode, 0, verified.stderr)
        rejected = self.verify(work, 'expired.pem', 'localhost')
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn('certificate has expired', rejected.stderr)


if __name__ == '__main__':
    unittest.main()
