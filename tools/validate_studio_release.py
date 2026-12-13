"""Validate an official Studio export against a reviewed local release receipt.

The receipt pairs source/asset hashes with an exported package. It is not a
signature or decryption proof; only Studio can build the encrypted package.
"""
from __future__ import annotations
import hashlib
import json
import re
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def packaged_data(source: Path, manifest: dict) -> dict[str, bytes]:
    """All (and only) locally reviewed Studio data entries; old releases have none."""
    declared = manifest.get('data_files', [])
    if not isinstance(declared, list):
        raise ValueError('manifest.data_files must be a list')
    dest = source / 'data'
    on_disk = sorted(dest.iterdir()) if dest.is_dir() else []
    content: dict[str, bytes] = {}
    for entry in declared:
        name = entry.get('name') if isinstance(entry, dict) else None
        if not isinstance(name, str) or not re.fullmatch(r'[A-Za-z0-9_-][A-Za-z0-9._-]{0,62}\.(?:txt|tsv|json)', name) or len(name)>64 or '..' in name:
            raise ValueError('invalid packaged data name')
        if name in content or entry.get('format') != name.rsplit('.',1)[1]:
            raise ValueError(f'duplicate or mismatched format for data/{name}')
        limit = entry.get('max_bytes')
        f = dest / name
        if type(limit) is not int or limit <= 0 or f.is_symlink() or not f.is_file() or not 0 < f.stat().st_size <= limit:
            raise ValueError(f'missing data/{name} or outside manifest max_bytes')
        content[name] = f.read_bytes()
    if set(content) != {f.name for f in on_disk}:
        raise ValueError('manifest.data_files does not match local data/')
    return content


def check_data_evidence(length: int, expected: dict[str, bytes], receipt: dict, package_sha: str) -> None:
    """The official export is opaque: a portion of the right size is not proof
    that the reviewed TSVs can be read. Bind independent Studio readback to
    this exact package and to each reviewed source file. Do not forge a
    receipt from local source or attempt to decode the package.
    """
    if not expected:
        if length:
            raise ValueError('undeclared package data section')
        return
    if not length:
        raise ValueError('packaged data section is absent')
    proof=receipt.get('data_review')
    if not isinstance(proof,dict) or proof.get('method')!='private-studio-readback-v1' or proof.get('package_sha256')!=package_sha:
        raise ValueError('missing exact-package private Studio data readback')
    files={'data/'+name: hashlib.sha256(value).hexdigest() for name,value in expected.items()}
    if proof.get('files')!=files:
        raise ValueError('Studio-read data hashes differ from the reviewed local sources')


def runtime_files(source: Path) -> dict[str, str]:
    files = [source / 'manifest.json']
    files += [p for p in source.rglob('*.lua') if 'docs' not in p.relative_to(source).parts]
    files += [p for p in (source / 'assets').glob('*') if p.is_file()]
    hashes = {p.relative_to(source).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
              for p in sorted(files)}
    for name,value in packaged_data(source,json.loads((source/'manifest.json').read_text())).items():
        hashes['data/'+name]=hashlib.sha256(value).hexdigest()
    return hashes

def validate(source: Path, package: Path, receipt: Path | None = None) -> list[str]:
    errors = []
    try:
        manifest = json.loads((source / 'manifest.json').read_text())
        version = manifest['version']
        receipt = receipt or ROOT / 'releases' / f'{version}.json'
        record = json.loads(receipt.read_text())
        if record.get('version') != version:
            errors.append('release receipt version disagrees with source')
        if record.get('files') != runtime_files(source):
            errors.append('source/assets differ from reviewed Studio export; export and review a new package')
        data = package.read_bytes()
        package_sha=hashlib.sha256(data).hexdigest()
        if record.get('package_sha256') != package_sha:
            errors.append('package SHA-256 differs from reviewed Studio export')
        if len(data) < 128 or data[:4] != b'XTAP':
            return errors + ['not an XTAP package']
        fmt, header = struct.unpack_from('<HH', data, 4)
        total, mask = struct.unpack_from('<II', data, 8)
        if (fmt, header, total) != (1, 128, len(data)):
            errors.append('invalid XTAP header')
        sections = [struct.unpack_from('<II', data, off) for off in (16, 24, 32, 48, 56)]
        for offset, length in sections:
            if length and (offset < 128 or offset + length > len(data)):
                return errors + ['XTAP section outside package bounds']
        mo, ml = sections[0]
        packed = json.loads(data[mo:mo+ml])
        for key, value in manifest.items():
            if packed.get(key) != value:
                errors.append(f'packed manifest {key} differs from source')
        if packed.get('dek_wrap_alg') != 'P256-ECDH-HKDF-SHA256-AESKW':
            errors.append('expected an official Studio export, not the legacy community packer')
        lua = [source / name for name in runtime_files(source) if name.endswith('.lua')]
        if not mask & 2 or sections[1][1] != 16 + 104 * len(lua) + sum(p.stat().st_size for p in lua):
            errors.append('code section length differs from source modules')
        expected_data = packaged_data(source,manifest)
        start, length = sections[4]
        check_data_evidence(length,expected_data,record,package_sha)
        io, il = sections[3]
        icons = data[io:io+il]
        if icons[:4] != b'XTAB' or len(icons) < 144:
            errors.append('device icon table missing')
        elif any(icons[64+i*40:88+i*40].split(b'\0')[0] != name
                 for i, name in enumerate((b'app_icon_s', b'app_icon_l'))):
            errors.append('small/large device icons missing')
    except (OSError, ValueError, KeyError, TypeError, struct.error) as exc:
        errors.append(f'Studio release validation: {exc}')
    return errors
