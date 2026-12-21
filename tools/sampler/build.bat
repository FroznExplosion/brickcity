@rem Builds sampler.exe beside this file (Docs/TerrainGen2.md 21).
@call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" >nul
@cd /d "%~dp0"
cl /nologo /O2 /EHsc /std:c++17 sampler.cpp /Fe:sampler.exe
@del /q sampler.obj 2>nul
