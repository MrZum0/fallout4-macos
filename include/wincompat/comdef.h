#pragma once
#include <windows.h>

class _com_error {
    HRESULT _hr;
public:
    _com_error(HRESULT hr = 0, void *perrinfo = 0, bool fAddRef = false) : _hr(hr) { (void)perrinfo; (void)fAddRef; }
    virtual ~_com_error() {}
    HRESULT Error() const noexcept { return _hr; }
    const char *ErrorMessage() const { return ""; }
};
