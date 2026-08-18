##################################################################################
## GitHub      : wwa9981
## File Name   : trun.py
## Description : run script
##       [usage] trun
##               trun -image_num 20
##               trun -dir_name debug1
##               trun -gui
##               trun -seed 42
##               trun -waveform test_20260818_121750#tb_top.wdb   # 저장해둔 waveform 만 GUI 로 열기 (재빌드#재실행 없음)
##################################################################################
## Version
## 2026.08.18 : init
##################################################################################
import argparse
import datetime
import glob
import os
import subprocess
import sys

def parse_args():
    ap = argparse.ArgumentParser(
        description="argument for simulation")
    ap.add_argument("-image_num", type=int, default=None,
                     help="the number of image for simulation (default : total image in image/)")
    ap.add_argument("-dir_name", type=str, default=None,
                     help="output directory name (default : test_YYYYMMDD_HHMMSS)")
    ap.add_argument("-gui", action="store_true",
                     help="Vivado GUI (default : prompt)")
    ap.add_argument("-seed", type=int, default=None,
                     help="simulation random seed (decimal)")
    ap.add_argument("-waveform", type=str, default=None, metavar="<wdb_file>",
                     help="open a previously saved waveform(.wdb) in GUI - skips build/run entirely")
    return ap.parse_args()


def run(cmd, cwd):  # command execute
    print(f"[TRUN] %> {cmd}")
    proc = subprocess.run(cmd, shell=True, cwd=cwd)
    return proc.returncode


def open_waveform(wdb_arg, sim_dir):
    """-waveform <wdb_file> : open wdb file xsim -gui (no build/sim)."""
    if not wdb_arg.endswith(".wdb"):
        print(f"[TRUN] ERROR : -waveform supports only .wdb file (received '{wdb_arg}')")
        sys.exit(1)

    wdb_path = os.path.abspath(wdb_arg)
    if wdb_path is None:
        print(f"[TRUN] ERROR : There's no dump file : '{wdb_arg}'")
        sys.exit(1)

    print(f"[TRUN] opening waveform : {wdb_path}")
    run(f"xsim {wdb_path} -gui", cwd=sim_dir)


def main():
    args = parse_args()

    # ---- set simulation environment ----
    sim_dir = os.environ.get("sim")
    if sim_dir:
        sim_dir = os.path.abspath(sim_dir)
    else:
        sim_dir = os.getcwd()
        print(f"[TRUN] NOTICE : There's no 'sim' env variable. "
              f"Please set sim env first. (%> source source_sim.csh)")

    # ---- -waveform : 저장된 waveform 만 열고 끝 (빌드/시뮬레이션 진행 안 함) ----
    if args.waveform is not None:
        open_waveform(args.waveform, sim_dir)
        return

    # ---- output directory to save log/dump ----
    dir_name = args.dir_name or f"test_{datetime.datetime.now().strftime('%Y%m%d_%H%M%S')}"
    dir_path = os.path.join(sim_dir, dir_name)
    if os.path.exists(dir_path):
        print(f"[TRUN] ERROR : directory '{dir_name}' already exists - pick another -dir_name.")
        sys.exit(1)
    os.makedirs(dir_path)

    image_max = len(glob.glob(os.path.join(sim_dir, "image", "test_data_*.txt")))

    # ---- option ----
    image_num_arg = f"-testplusarg IMAGE_NUM={args.image_num}" if args.image_num is not None else ""
    seed_arg      = f"-sv_seed {args.seed}" if args.seed is not None else ""
    run_mode_arg  = "-gui" if args.gui else "-R"
    plusargs = " ".join(filter(None, [
        f"-testplusarg IMAGE_MAX={image_max}",
        f"-testplusarg RESULT_DIR={dir_name}",
        image_num_arg,
    ]))

    # remove previous build files
    run("rm -rf *.pb xsim.dir *.jou", cwd=sim_dir)

    # ---- DPI-C golden model compile (xsc -> xsim.dir/work/xsc/dpi.so) ----
    if run("xsc ../1_TB/dpi/npu_ref_model.cpp -v 1", cwd=sim_dir) != 0:
        print("[TRUN] xsc (DPI-C compile) failed")
        sys.exit(1)

    if run(f"xvlog -sv -f filelist.f -log {dir_name}/xvlog.log", cwd=sim_dir) != 0:
        print(f"[TRUN] xvlog failed - see {dir_name}/xvlog.log")
        sys.exit(1)

    elab_cmd = " ".join([
        "xelab tb_top -timescale 1ns/1ps -debug wave",
        f"-log {dir_name}/xelab.log",
        "-s tb_top -sv_lib dpi --cc_type sbct",
        f"-cov_db_dir {dir_name}/xsim.covdb",
    ])
    if run(elab_cmd, cwd=sim_dir) != 0:
        print(f"[TRUN] xelab failed - see {dir_name}/xelab.log")
        sys.exit(1)

    if args.gui:
        print(f"[TRUN][NOTICE] -gui mode : User must click 'Run All' in Vivado GUI"
              f"to generate coverage({dir_name}/cov_report/)")

    xsim_cmd = " ".join(filter(None, [
        f"xsim tb_top {run_mode_arg}",
        f"-wdb {dir_name}/tb_top.wdb",
        f"-log {dir_name}/test.log",
        seed_arg,
        plusargs,
    ]))
    run(xsim_cmd, cwd=sim_dir)

    xcrg_cmd = " ".join([
        "xcrg -report_format html",
        f"-cov_db_dir {dir_name}/xsim.covdb",
        "-cov_db_name tb_top",
        f"-report_dir {dir_name}/cov_report",
    ])
    run(xcrg_cmd, cwd=sim_dir)

    print(f"[TRUN] done -> {dir_name}/ "
          f"(xvlog.log, xelab.log, tb_top.wdb, test.log, layer_result.log, cov_report/)")


if __name__ == "__main__":
    main()
