import io,json,tempfile,unittest
from pathlib import Path
from render_worker import serve,PREFIX
class WorkerTests(unittest.TestCase):
    def test_multiple_requests_and_bad_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);(root/"Library").mkdir();(root/"output").mkdir()
            ref=root/"Library"/"test.wav";ref.touch()
            calls=[]
            def fake(text,reference,transcript,output):
                calls.append((text,transcript))
                Path(output).write_bytes(b"x"*48)
                print("diagnostic")
            def req(id):
                return {"op":"render","id":id,"text":"test","transcript":"reference","reference":str(ref),"output":str(root/"output"/(id+".wav"))}
            bad=req("bad");bad["reference"]="/etc/passwd"
            sink=io.StringIO()
            serve(io.StringIO("\n".join(json.dumps(x) for x in [req("a"),bad,req("b"),{"op":"quit"}])),sink,fake,root)
            rows=[json.loads(x[len(PREFIX):]) for x in sink.getvalue().splitlines()]
            self.assertEqual([r["ok"] for r in rows],[True,False,True])
            self.assertEqual(len(calls),2)
if __name__=="__main__":unittest.main()
