import importlib.util
import pathlib
import tempfile
import subprocess
import unittest
import hashlib
from datetime import datetime, timezone, timedelta

spec=importlib.util.spec_from_file_location("manifest", pathlib.Path(__file__).resolve().parents[1]/"recovery/manifest.py")
m=importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

class ManifestTests(unittest.TestCase):
    def test_sign_verify_and_tamper(self):
        with tempfile.TemporaryDirectory() as folder:
            root=pathlib.Path(folder)
            private=root/"private.pem"
            public=root/"public.pem"
            subprocess.run(["openssl","genpkey","-algorithm","ED25519","-out",str(private)],check=True)
            subprocess.run(["openssl","pkey","-in",str(private),"-pubout","-out",str(public)],check=True)
            name="20261130T000000Z-"+"a"*32+".dump.age"
            data=b"age-encryption.org/v1\nsynthetic"
            path=root/name
            path.write_bytes(data)
            result={"archive":name,"bytes":len(data),"sha256":hashlib.sha256(data).hexdigest(),"completed_at":datetime.now(timezone.utc).isoformat(),"uploaded":True,"download_verified":True}
            envelope=m.create(result,"a"*40,private)
            v=m.verify(envelope,public,48)
            m.check_archive(v,path)
            path.write_bytes(data[:-1]+b"x")
            with self.assertRaises(ValueError): m.check_archive(v,path)
            envelope["manifest"]["sha256"]="b"*64
            with self.assertRaises(subprocess.CalledProcessError): m.verify(envelope,public,48)
            result["completed_at"]=(datetime.now(timezone.utc)-timedelta(days=4)).isoformat()
            stale=m.create(result,"a"*40,private)
            with self.assertRaises(ValueError): m.verify(stale,public,48)
            result["download_verified"]=False
            with self.assertRaises(ValueError): m.create(result,"a"*40,private)
if __name__=="__main__": unittest.main()
