"""Source/receipt regression gate. Uses plain sample data, never a fake release receipt."""
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools'))
from validate_studio_release import packaged_data, check_data_evidence, runtime_files

class DataChecks(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.source=Path(self.temp.name)
        self.addCleanup(self.temp.cleanup)
        loc=ROOT/'source/ybx-studio'
        for f in ('manifest.json','index.lua'):
            shutil.copyfile(loc/f,self.source/f)
        shutil.copytree(loc/'data',self.source/'data')
        self.manifest=json.loads((self.source/'manifest.json').read_text())
    def test_exact_known_names_and_existing_supported_contract(self):
        d=packaged_data(self.source,self.manifest)
        self.assertEqual(self.manifest['api'],'2.26')
        self.assertEqual(set(d),{f'i18n-{c}.tsv' for c in 'uk be uz ky tg hy ka az tk ro'.split()})
        h=runtime_files(self.source)
        for k,v in d.items():self.assertEqual(h['data/'+k],hashlib.sha256(v).hexdigest())

    def test_receipt_not_fooled_by_equal_size_edits(self):
        old=runtime_files(self.source);p=self.source/'data/i18n-uk.tsv'
        v=p.read_bytes();p.write_bytes(v[:5]+bytes([v[5]^1])+v[6:])
        self.assertNotEqual(old,runtime_files(self.source))
    def test_reject_undeclared_file(self):
        (self.source/'data/extra.txt').write_text('not reviewed')
        with self.assertRaises(ValueError):packaged_data(self.source,self.manifest)
    def test_reject_missing_duplicate_or_too_large(self):
        e=self.manifest['data_files'][0];self.manifest['data_files'].append(e)
        with self.assertRaises(ValueError):packaged_data(self.source,self.manifest)
        self.manifest['data_files'].pop();e['max_bytes']=1
        with self.assertRaises(ValueError):packaged_data(self.source,self.manifest)
        (self.source/'data'/e['name']).unlink()
        with self.assertRaises(ValueError):packaged_data(self.source,self.manifest)
    def test_encrypted_bytes_alone_do_not_prove_content(self):
        d={'x.tsv':b'books','y.tsv':b'other'};p='31'*32
        h={'data/'+n:hashlib.sha256(v).hexdigest() for n,v in d.items()}
        proof={'method':'private-studio-readback-v1','package_sha256':p,'files':h}
        check_data_evidence(512,d,{'data_review':proof},p)
        for length,record,sha in ((0,{'data_review':proof},p),(512,{},p),(512,{'data_review':proof},'90'*32),
                                  (512,{'data_review':{**proof,'files':{}}},p),
                                  (512,{'data_review':{**proof,'method':'locally-assumed'}},p)):
            with self.assertRaises(ValueError):check_data_evidence(length,d,record,sha)
        with self.assertRaises(ValueError):check_data_evidence(512,{'x.tsv':b'Books','y.tsv':b'other'},{'data_review':proof},p)
    def test_older_receipts_need_no_data(self):
        shutil.rmtree(self.source/'data');self.manifest.pop('data_files')
        (self.source/'manifest.json').write_text(json.dumps(self.manifest))
        self.assertEqual(packaged_data(self.source,self.manifest),{})
        self.assertFalse(any(k.startswith('data/') for k in runtime_files(self.source)))
        check_data_evidence(0,{},{},'old')
        with self.assertRaises(ValueError):check_data_evidence(128,{},{},'old')
