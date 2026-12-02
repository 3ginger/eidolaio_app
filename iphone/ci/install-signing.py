"""Install Eidola signing material in a job keychain; preserve shared Mac state."""
import json, shlex
import base64
import datetime
import hashlib
import os
import pathlib
import plistlib
import secrets
import subprocess
from signing import matches


def run(args, **kwargs):
    result = subprocess.run(args, capture_output=True, **kwargs)
    if result.returncode:
        raise RuntimeError(f"Signing setup failed at {args[0]} {args[1]}; credential output withheld")
    return result.stdout


def main():
    if os.environ.get('RUNNER_ENVIRONMENT') not in {'github-hosted','self-hosted'}:
        raise RuntimeError('Signing setup requires an Actions runner')
    for name in ['IOS_DISTRIBUTION_P12_BASE64', 'IOS_DISTRIBUTION_P12_PASSWORD', 'IOS_PROVISION_PROFILE_BASE64']:
        if not os.environ.get(name):
            raise RuntimeError(f'Missing {name}')
    root = pathlib.Path(os.environ['RUNNER_TEMP'])
    p12 = root / 'eidola-distribution.p12'
    profile = root / 'eidola.mobileprovision'
    keychain = root / 'eidola-signing.keychain-db'
    os.umask(0o077)
    state=(pathlib.Path.home()/'.local/state/mac-mini-builds/signing-restore.json') if os.environ.get('RUNNER_ENVIRONMENT')=='self-hosted' else root/'signing-restore.json'
    state.parent.mkdir(parents=True,exist_ok=True)
    if state.exists():raise RuntimeError('Previous signing state needs recovery')
    restore={'tempRoot':str(root),'keychain':keychain.name,'keychains':shlex.split(run(['security','list-keychains','-d','user']).decode()),'profiles':{}}
    def save_restore():
        tmp=state.with_suffix('.tmp');tmp.write_text(json.dumps(restore));tmp.replace(state)
    save_restore()
    p12.write_bytes(base64.b64decode(os.environ['IOS_DISTRIBUTION_P12_BASE64'], validate=True))
    profile.write_bytes(base64.b64decode(os.environ['IOS_PROVISION_PROFILE_BASE64'], validate=True))
    data = plistlib.loads(run(['security', 'cms', '-D', '-i', str(profile)]))
    required = plistlib.loads((pathlib.Path(__file__).resolve().parents[1] / 'Config/Eidola.entitlements').read_bytes())
    if not matches(data, required, datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)):
        raise RuntimeError('Expected a current Eidola App Store profile with Sign in with Apple and Associated Domains')
    certificate = run(['/usr/bin/openssl', 'pkcs12', '-in', str(p12), '-clcerts', '-nokeys', '-passin', 'env:IOS_DISTRIBUTION_P12_PASSWORD'])
    der = run(['/usr/bin/openssl', 'x509', '-outform', 'DER'], input=certificate)
    run(['/usr/bin/openssl', 'x509', '-checkend', '0', '-noout'], input=certificate)
    if der not in data['DeveloperCertificates']:
        raise RuntimeError('The profile does not include the distribution certificate')
    fingerprint = hashlib.sha1(der).hexdigest().upper()
    password = secrets.token_urlsafe(48)
    run(['security', 'create-keychain', '-p', password, str(keychain)])
    run(['security', 'set-keychain-settings', '-lut', '21600', str(keychain)])
    run(['security', 'unlock-keychain', '-p', password, str(keychain)])
    run(['security', 'import', str(p12), '-P', os.environ['IOS_DISTRIBUTION_P12_PASSWORD'], '-t', 'cert', '-f', 'pkcs12', '-k', str(keychain), '-T', '/usr/bin/codesign', '-T', '/usr/bin/security'])
    run(['security', 'set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s', '-k', password, str(keychain)])
    run(['security', 'list-keychains', '-d', 'user', '-s', str(keychain), *restore['keychains']])
    identities = run(['security', 'find-identity', '-v', '-p', 'codesigning', str(keychain)]).decode()
    if fingerprint not in identities or 'Apple Distribution:' not in identities:
        raise RuntimeError('The P12 does not contain a valid Apple Distribution private-key identity')
    if not all(c in '0123456789abcdefABCDEF-' for c in data['UUID']):
        raise RuntimeError('Invalid profile UUID')
    for folder in ['Library/MobileDevice/Provisioning Profiles', 'Library/Developer/Xcode/UserData/Provisioning Profiles']:
        destination = pathlib.Path.home() / folder
        destination.mkdir(parents=True, exist_ok=True)
        target=destination / (data['UUID'] + '.mobileprovision')
        restore['profiles'][str(target)]=base64.b64encode(target.read_bytes()).decode() if target.exists() else None
        save_restore()
        target.write_bytes(profile.read_bytes())
    print('Distribution identity and matching App Store profile installed; expiry ' + data['ExpirationDate'].date().isoformat())


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        # Do not print subprocess stderr, certificates, decoded profiles, or secret values.
        print(str(error) if isinstance(error, RuntimeError) else 'Invalid signing material; details withheld')
        raise SystemExit(1)
