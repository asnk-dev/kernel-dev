{
  lib,
  buildPythonApplication,
  fetchPypi,
  hatchling,
  aiosqlite,
  docutils,
  platformdirs,
  pygls,
  websockets,
}:

buildPythonApplication rec {
  pname = "esbonio";
  version = "2.1.0";
  pyproject = true;

  src = fetchPypi {
    inherit pname version;
    hash = "sha256-f9aXNhbIhomAD/PeF86SnG3+NP7fbiwULit86riy670=";
  };

  nativeBuildInputs = [ hatchling ];

  propagatedBuildInputs = [
    aiosqlite
    docutils
    platformdirs
    pygls
    websockets
  ];

  pythonImportsCheck = [ "esbonio" ];

  meta = {
    description = "Language server for Sphinx and docutils documentation projects";
    homepage = "https://github.com/swyddfa/esbonio";
    license = lib.licenses.mit;
    mainProgram = "esbonio";
  };
}
