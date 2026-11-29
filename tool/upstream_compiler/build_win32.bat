@echo off
rem Builds tool/upstream_compiler/compiler_logs as a 32-bit x86 program with
rem MSVC and prints the 32-bit x86 logs (see build.sh for the others):
rem
rem   build_win32.bat <asmjit-src> <build-dir>
rem
rem The program is linked twice at fixed, different image bases; the
rem absolute addresses of the host functions are the integers that differ
rem between compiler_<config>.txt and compiler_<config>.base2.txt, which
rem tool/gen_compiler_logs.dart replaces by <addr>.
setlocal
set SRC=%~1
set OUT=%~2
set HERE=%~dp0
set VS=C:\Program Files\Microsoft Visual Studio\18\Community
call "%VS%\VC\Auxiliary\Build\vcvars32.bat" >nul || exit /b 1
set CMAKE="%VS%\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
%CMAKE% -S "%SRC%" -B "%OUT%\lib-x86" -G "NMake Makefiles" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON > "%OUT%\cmake-x86.log" 2>&1 || exit /b 2
%CMAKE% --build "%OUT%\lib-x86" --target asmjit > "%OUT%\build-x86.log" 2>&1 || exit /b 3
cd /d "%OUT%"
cl /nologo /MD /std:c++17 /O1 /EHsc /DASMJIT_STATIC /I"%SRC%" /c "%HERE%compiler_logs.cpp" /Fo:compiler_logs-x86.obj > cl-x86.log 2>&1 || exit /b 4
link /nologo /DYNAMICBASE:NO /FIXED /BASE:0x01000000 compiler_logs-x86.obj lib-x86\asmjit.lib /OUT:compiler_logs-x86.exe >> cl-x86.log 2>&1 || exit /b 5
link /nologo /DYNAMICBASE:NO /FIXED /BASE:0x31000000 compiler_logs-x86.obj lib-x86\asmjit.lib /OUT:compiler_logs-x86-base2.exe >> cl-x86.log 2>&1 || exit /b 6
for %%c in (x86-linux x86-win) do (
  compiler_logs-x86.exe %%c > compiler_%%c.txt || exit /b 7
  compiler_logs-x86-base2.exe %%c > compiler_%%c.base2.txt || exit /b 8
  compiler_logs-x86.exe %%c ra-debug > compiler_ra-%%c.txt || exit /b 9
  compiler_logs-x86-base2.exe %%c ra-debug > compiler_ra-%%c.base2.txt || exit /b 10
)
echo BUILD-OK
