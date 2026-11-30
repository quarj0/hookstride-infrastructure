import importlib.util
import pathlib
import unittest

path = pathlib.Path(__file__).resolve().parents[1] / "neon/patch_operator.py"
spec = importlib.util.spec_from_file_location("patch_operator", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class PatchTests(unittest.TestCase):
    fixture = """def endpoints():
    ref = 'HOOKSTRIDE_SYNC_SOURCE_PROJECT'
    raise ValueError('pinned Supabase project')

def relation(name):
    return name

def refresh():
    with source, target:
        tables, specs = compatibility(source, target)
"""
    def test_patch(self):
        result = module.patch(self.fixture)
        self.assertIn("HOOKSTRIDE_SYNC_SOURCE_HOST", result)
        self.assertIn("hookstride_backup", result)
        self.assertIn("verify-full", result)
        self.assertIn("hookstride_recovery", result)
        self.assertNotIn("HOOKSTRIDE_SYNC_SOURCE_PROJECT", result)
        self.assertEqual(result.count("tables, specs = compatibility(source, target)"), 1)
    def test_refuses_unknown_upstream(self):
        with self.assertRaises(ValueError):
            module.patch(self.fixture.replace("pinned Supabase project", "changed"))
        with self.assertRaises(ValueError):
            module.patch(self.fixture.replace("tables, specs = compatibility(source, target)", "pass"))

if __name__ == "__main__":
    unittest.main()
