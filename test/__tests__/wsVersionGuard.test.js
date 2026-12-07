// CVE-2026-140009: ws memory exhaustion, fixed in 8.23.0, 7.5.14, 6.2.7 and 5.2.8.
const lockfile = require('../../package-lock.json');

const FIXED_BY_MAJOR = {
    5: [5, 2, 8],
    6: [6, 2, 7],
    7: [7, 5, 14],
    8: [8, 23, 0]
};

const isPatched = (version) => {
    const [release, prerelease] = version.split('+')[0].split('-');
    const parts = release.split('.').map(Number);
    const fixed = FIXED_BY_MAJOR[parts[0]];
    if (!fixed) {
        return parts[0] > 8;
    }
    for (let i = 0; i < 3; i++) {
        if (parts[i] !== fixed[i]) {
            return parts[i] > fixed[i];
        }
    }
    return prerelease === undefined;
};

const lockedWs = Object.entries(lockfile.packages)
    .filter(
        ([path]) =>
            path === 'node_modules/ws' || path.endsWith('/node_modules/ws')
    )
    .map(([path, pkg]) => [path, pkg.version]);

describe('ws CVE-2026-140009 guard', () => {
    it('lockfile resolves ws', () => {
        expect(lockedWs.length).toBeGreaterThan(0);
    });

    it.each(lockedWs)('%s (%s) is a patched version', (path, version) => {
        expect(isPatched(version)).toBe(true);
    });

    it.each(lockedWs)('installed %s is a patched version', (path) => {
        const installed = require(`../../${path}/package.json`);
        expect(isPatched(installed.version)).toBe(true);
    });

    it('rejects vulnerable versions', () => {
        [
            '8.21.0',
            '8.22.2',
            '8.23.0-rc.1',
            '7.5.13',
            '6.2.6',
            '5.2.7',
            '4.1.0'
        ].forEach((v) => expect(isPatched(v)).toBe(false));
        [
            '8.23.0',
            '8.23.1',
            '8.23.1+build.1',
            '8.24.0-rc.1',
            '7.5.14',
            '6.2.7',
            '5.2.8'
        ].forEach((v) => expect(isPatched(v)).toBe(true));
    });
});
