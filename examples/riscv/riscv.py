"""lanecheck on a triplicated chip that we did not write: a public RISC-V with three whole cores and a voter.

    python examples/riscv/riscv.py [work folder]        needs yosys, yices and iverilog on the PATH, and PDK_ROOT (or LIB, the Liberty file of SKY130 hd)

Source: https://github.com/StackedArchitect/Fault-Tolerant-RISCV (MIT, Copyright (c) 2025 Arvind), downloaded at a fixed commit. We take
`tmr_risc_v_system`: the three cores, the voter and the recovery controller, without the wrapper that adds SECDED memories around them.
Each core is synthesised on its own, and the data memory inside each core goes from 1024 bytes to 16, because here it is made of
flip-flops. The register file uses the falling edge of the clock and the rest the rising one."""

import os, re, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
URL, COMMIT, TOP, LANE = (
    "https://github.com/StackedArchitect/Fault-Tolerant-RISCV",
    "c157461d8b4eda78a623051ef42a1771c5867bf6",
    "tmr_risc_v_system",
    r"core_([abc])\b",
)
SHARED = r"^voter\."  # the voter is one copy, whatever each of its gates reads
DATA = [
    "final_pc",
    "final_alu_result",
    "final_write_data",
    "final_data_addr",
    "final_mem_write",
    "final_mem_read",
]  # error_detected and recovery_active report the fault, so they are meant to change


def sources(work):
    """The Verilog files of the original, at that commit, with the smaller memory."""
    repo, src = work / "original", work / "src"
    if not repo.exists():
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        subprocess.run(["git", "-C", str(repo), "fetch", "-q", "--depth", "1", URL, COMMIT], check=True)
        subprocess.run(["git", "-C", str(repo), "checkout", "-q", "FETCH_HEAD"], check=True)
    src.mkdir(exist_ok=True)
    files = []
    for f in sorted((repo / "TMR Sources Codes").glob("*.v")):
        if f.name.startswith("tb_") or f.name == "fault_tolerant_risc_v_processor.v":
            continue
        t = f.read_text()
        if f.name == "MEM_STAGE.v":
            assert "mem[1023:0]" in t
            t = t.replace("mem[1023:0]", "mem[15:0]")
        g = src / f.name.replace(" ", "_")
        g.write_text(t)
        files.append(g)
    return files


def gates(work, liberty):
    """RTL to SKY130 gates, with the hierarchy kept."""
    out = work / "riscv.v"
    read = "".join(f"read_verilog {f}; " for f in sources(work))
    s = (
        f"{read}hierarchy -top {TOP}; synth -top {TOP}; dfflibmap -liberty {liberty}; abc -liberty {liberty}; "
        f"hilomap -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO; opt_clean; write_verilog -noattr {out}"
    )
    subprocess.run(["yosys", "-q", "-p", s], check=True, capture_output=True)
    return out


def independent(net, work):
    """The findings again in Icarus Verilog, on the same gates and without lanecheck."""
    text = net.read_text()
    voter = text[text.index("module voter_block") :]
    voter = voter[: voter.index("endmodule")]
    cells = [
        (c, re.search(r"\.([XY])\(", p)[1])
        for c, p in re.findall(r"sky130_fd_sc_hd__\w+ (\S+) \((.*?)\);", voter, re.S)
        if re.search(r"\.[XY]\(", p)
    ]
    use = lambda verb, val="": " ".join(
        f"{k}: {verb} v.{n}.{y}{val.format(n=n, y=y)};" for k, (n, y) in enumerate(cells)
    )
    tb = work / "confirm.v"
    tb.write_text(f"""`timescale 1ns/1ps
module confirm;
 // the whole chip, twice: g is healthy, and in t core A gives garbage, works again, and then gets one wrong bit
 reg clk = 0, rst = 1; reg [31:0] ins = 32'h13, dat = 0; integer i, r, s = 5, hit = 0, mr = 0, others = 0, late = 0; reg bad; always #5 clk = ~clk;
 wire [31:0] pc0, alu0, wd0, ad0, pc1, alu1, wd1, ad1; wire mw0, mr0, mw1, mr1, e1;
 {TOP} g (.clk(clk), .rst(rst), .instruction(ins), .data_memory_read(dat), .final_pc(pc0), .final_alu_result(alu0), .final_write_data(wd0), .final_data_addr(ad0), .final_mem_write(mw0), .final_mem_read(mr0), .error_detected(), .recovery_active());
 {TOP} t (.clk(clk), .rst(rst), .instruction(ins), .data_memory_read(dat), .final_pc(pc1), .final_alu_result(alu1), .final_write_data(wd1), .final_data_addr(ad1), .final_mem_write(mw1), .final_mem_read(mr1), .error_detected(e1), .recovery_active());
 // the voter alone, with the same data from the three cores
 reg [31:0] alu, pc, wd; reg mw; wire [31:0] oalu, opc, owd; wire omw;
 voter_block v (.core_a_alu(alu), .core_b_alu(alu), .core_c_alu(alu), .core_a_pc(pc), .core_b_pc(pc), .core_c_pc(pc), .core_a_mem_write(mw), .core_b_mem_write(mw), .core_c_mem_write(mw),
  .core_a_write_data(wd), .core_b_write_data(wd), .core_c_write_data(wd), .voted_alu_result(oalu), .voted_pc(opc), .voted_mem_write(omw), .voted_write_data(owd), .voter_state());
 initial begin
  repeat (4) @(negedge clk); rst = 0;
  for (i = 0; i < 500; i = i + 1) begin @(posedge clk); #1 ins = $random(s); dat = $random(s);
   force t.core_a_pc = $random(s); force t.core_a_alu_result = $random(s); force t.core_a_write_data = $random(s); force t.core_a_mem_write = $random(s); force t.core_a_mem_read = $random(s);
   #7 if (mr0 !== mr1) mr = mr + 1; if ({{pc0, alu0, wd0, ad0, mw0}} !== {{pc1, alu1, wd1, ad1, mw1}}) others = others + 1; end
  $display("Icarus, core A lost for %0d cycles: final_mem_read wrong in %0d, the other data outputs in %0d", i, mr, others);
  release t.core_a_pc; release t.core_a_alu_result; release t.core_a_write_data; release t.core_a_mem_write; release t.core_a_mem_read;
  @(posedge clk); #1 force t.core_a.if_s.pc = t.core_a.if_s.pc ^ 8; @(posedge clk); #1 release t.core_a.if_s.pc;
  for (i = 0; i < 500; i = i + 1) begin @(posedge clk); #8 if ({{t.core_a_pc, t.core_a_alu_result}} !== {{t.core_b_pc, t.core_b_alu_result}}) late = late + 1; end
  $display("Icarus, one wrong bit in the program counter of core A, once: it disagrees with core B in %0d of the next %0d cycles", late, i);
  for (i = 0; i < {len(cells)}; i = i + 1) begin bad = 0;
   for (r = 0; r < 50; r = r + 1) begin alu = $random(s); pc = $random(s); wd = $random(s); mw = $random(s);
    #1 if ({{oalu, opc, owd, omw}} !== {{alu, pc, wd, mw}}) begin $display("the healthy voter is wrong"); $finish; end
    case (i) {use("force", " = ~v.{n}.{y}")} endcase
    #1 if ({{oalu, opc, owd, omw}} !== {{alu, pc, wd, mw}}) bad = 1;
    case (i) {use("release")} endcase end
   hit = hit + bad; end
  $display("Icarus, three healthy cores: %0d of the %0d gates of the voter can spoil an output on their own", hit, i); $finish; end
endmodule
""")
    models = Path(os.environ["LIB"]).parents[1] / "verilog"
    exe = work / "confirm.vvp"
    subprocess.run(
        [
            "iverilog",
            "-g2012",
            "-DFUNCTIONAL",
            "-DUNIT_DELAY=#0",
            "-s",
            "confirm",
            "-o",
            str(exe),
            str(models / "primitives.v"),
            str(models / "sky130_fd_sc_hd.v"),
            str(net),
            str(tb),
        ],
        check=True,
        stderr=subprocess.DEVNULL,
    )
    return [
        l
        for l in subprocess.run(["vvp", "-n", str(exe)], capture_output=True, text=True).stdout.splitlines()
        if l.startswith(("Icarus", "the healthy"))
    ]


if __name__ == "__main__":
    import lanecheck

    work = Path(sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp()).resolve()
    work.mkdir(parents=True, exist_ok=True)
    lib = os.environ.setdefault("LIB", f"{os.environ.get('PDK_ROOT', '.')}/sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib")
    net = gates(work, lib)
    lanecheck.main(
        [
            str(net),
            "--liberty",
            lib,
            "--top",
            TOP,
            "--lane",
            LANE,
            "--shared",
            SHARED,
            "--must",
            ",".join(DATA),
            "--reset",
            "rst=1",
            "--json",
            str(work / "riscv.json"),
        ]
    )
    print("\n" + "\n".join(independent(net, work)))
