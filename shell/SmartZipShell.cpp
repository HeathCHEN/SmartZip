#include <windows.h>
#include <shobjidl.h>
#include <shlwapi.h>
#include <objbase.h>
#include <new>
#include <string>
#include <vector>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "shlwapi.lib")

// {3F6B8BCA-6016-4335-B782-95770A6EB705}
static const CLSID CLSID_SmartZipCommand =
    { 0x3F6B8BCA, 0x6016, 0x4335, { 0xB7, 0x82, 0x95, 0x77, 0x0A, 0x6E, 0xB7, 0x05 } };

static LONG g_refCount = 0;
static HMODULE g_module = nullptr;
static wchar_t g_smartZip[MAX_PATH] = {};
static wchar_t g_icon[MAX_PATH + 16] = {};

static void AppendQuoted(std::wstring& out, const std::wstring& value)
{
    out += L'"';
    size_t trailing = 0;
    for (size_t i = value.size(); i > 0 && value[i - 1] == L'\\'; --i)
        trailing++;
    for (wchar_t c : value)
    {
        if (c == L'"')
            out += L'\\';
        out += c;
    }
    for (size_t i = 0; i < trailing; ++i)
        out += L'\\';
    out += L'"';
}

static HRESULT LaunchAction(const wchar_t* action, IShellItemArray* items)
{
    if (!action || !items)
        return E_INVALIDARG;

    DWORD count = 0;
    if (FAILED(items->GetCount(&count)) || count == 0)
        return S_OK;

    std::wstring commandLine = L"\"";
    commandLine += g_smartZip;
    commandLine += L"\" ";
    commandLine += action;
    commandLine += L" --";

    for (DWORD i = 0; i < count; ++i)
    {
        IShellItem* item = nullptr;
        if (FAILED(items->GetItemAt(i, &item)) || !item)
            continue;
        PWSTR path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) && path)
        {
            commandLine += L' ';
            AppendQuoted(commandLine, path);
            CoTaskMemFree(path);
        }
        item->Release();
    }

    std::wstring directory(g_smartZip);
    size_t slash = directory.find_last_of(L'\\');
    if (slash != std::wstring::npos)
        directory.resize(slash);

    STARTUPINFOW si = {};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi = {};
    if (!CreateProcessW(nullptr, &commandLine[0], nullptr, nullptr, FALSE, 0, nullptr,
        directory.c_str(), &si, &pi))
        return HRESULT_FROM_WIN32(GetLastError());

    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return S_OK;
}

static HRESULT LaunchSettings()
{
    std::wstring commandLine = L"\"";
    commandLine += g_smartZip;
    commandLine += L"\"";

    std::wstring directory(g_smartZip);
    size_t slash = directory.find_last_of(L'\\');
    if (slash != std::wstring::npos)
        directory.resize(slash);

    STARTUPINFOW si = {};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi = {};
    if (!CreateProcessW(nullptr, &commandLine[0], nullptr, nullptr, FALSE, 0, nullptr,
        directory.c_str(), &si, &pi))
        return HRESULT_FROM_WIN32(GetLastError());

    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return S_OK;
}

class CCommand final : public IExplorerCommand
{
public:
    CCommand(bool root, const wchar_t* title, const wchar_t* action)
        : m_ref(1), m_root(root), m_title(title), m_action(action)
    {
        InterlockedIncrement(&g_refCount);
    }

    IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override
    {
        if (!ppv)
            return E_POINTER;
        *ppv = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IExplorerCommand))
            *ppv = static_cast<IExplorerCommand*>(this);
        else
            return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }

    IFACEMETHODIMP_(ULONG) AddRef() override
    {
        return (ULONG)InterlockedIncrement(&m_ref);
    }

    IFACEMETHODIMP_(ULONG) Release() override
    {
        ULONG value = (ULONG)InterlockedDecrement(&m_ref);
        if (value == 0)
            delete this;
        return value;
    }

    IFACEMETHODIMP GetTitle(IShellItemArray*, PWSTR* title) override
    {
        return SHStrDupW(m_title, title);
    }

    IFACEMETHODIMP GetIcon(IShellItemArray*, PWSTR* icon) override
    {
        return SHStrDupW(g_icon, icon);
    }

    IFACEMETHODIMP GetToolTip(IShellItemArray*, PWSTR*) override
    {
        return E_NOTIMPL;
    }

    IFACEMETHODIMP GetCanonicalName(GUID* canonicalName) override
    {
        if (!canonicalName)
            return E_POINTER;
        *canonicalName = m_root ? CLSID_SmartZipCommand : GUID_NULL;
        return S_OK;
    }

    IFACEMETHODIMP GetState(IShellItemArray*, BOOL, EXPCMDSTATE* state) override
    {
        if (!state)
            return E_POINTER;
        *state = ECS_ENABLED;
        return S_OK;
    }

    IFACEMETHODIMP Invoke(IShellItemArray* items, IBindCtx*) override
    {
        if (m_root)
            return S_OK;
        if (!m_action || m_action[0] == 0)
            return LaunchSettings();
        return LaunchAction(m_action, items);
    }

    IFACEMETHODIMP GetFlags(EXPCMDFLAGS* flags) override
    {
        if (!flags)
            return E_POINTER;
        *flags = m_root ? ECF_HASSUBCOMMANDS : ECF_DEFAULT;
        return S_OK;
    }

    IFACEMETHODIMP EnumSubCommands(IEnumExplorerCommand** commands) override;

private:
    ~CCommand()
    {
        InterlockedDecrement(&g_refCount);
    }

    LONG m_ref;
    bool m_root;
    const wchar_t* m_title;
    const wchar_t* m_action;
};

class CEnumCommands final : public IEnumExplorerCommand
{
public:
    CEnumCommands()
        : m_ref(1), m_index(0)
    {
        InterlockedIncrement(&g_refCount);
        m_commands.push_back(new (std::nothrow) CCommand(false, L"智能解压", L"x"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"解压到…", L"xto"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"解压到当前位置", L"xhere"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"解压前预览", L"preview"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"检查压缩包", L"t"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"用 7-Zip 打开", L"o"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"创建压缩包", L"a"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"指定文件名编码解压", L"xc"));
        m_commands.push_back(new (std::nothrow) CCommand(false, L"打开 SmartZip 设置", L""));
    }

    IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override
    {
        if (!ppv)
            return E_POINTER;
        *ppv = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IEnumExplorerCommand))
            *ppv = static_cast<IEnumExplorerCommand*>(this);
        else
            return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }

    IFACEMETHODIMP_(ULONG) AddRef() override
    {
        return (ULONG)InterlockedIncrement(&m_ref);
    }

    IFACEMETHODIMP_(ULONG) Release() override
    {
        ULONG value = (ULONG)InterlockedDecrement(&m_ref);
        if (value == 0)
            delete this;
        return value;
    }

    IFACEMETHODIMP Next(ULONG celt, IExplorerCommand** commands, ULONG* fetched) override
    {
        if (!commands)
            return E_POINTER;
        ULONG written = 0;
        while (written < celt && m_index < m_commands.size())
        {
            IExplorerCommand* command = m_commands[m_index];
            if (!command)
                break;
            command->AddRef();
            commands[written++] = command;
            m_index++;
        }
        if (fetched)
            *fetched = written;
        return written == celt ? S_OK : S_FALSE;
    }

    IFACEMETHODIMP Skip(ULONG celt) override
    {
        m_index += celt;
        if (m_index > m_commands.size())
            m_index = m_commands.size();
        return S_OK;
    }

    IFACEMETHODIMP Reset() override
    {
        m_index = 0;
        return S_OK;
    }

    IFACEMETHODIMP Clone(IEnumExplorerCommand** clone) override
    {
        if (!clone)
            return E_POINTER;
        *clone = nullptr;
        CEnumCommands* copy = new (std::nothrow) CEnumCommands();
        if (!copy)
            return E_OUTOFMEMORY;
        copy->m_index = m_index;
        *clone = copy;
        return S_OK;
    }

private:
    ~CEnumCommands()
    {
        for (auto command : m_commands)
            if (command)
                command->Release();
        InterlockedDecrement(&g_refCount);
    }

    LONG m_ref;
    size_t m_index;
    std::vector<IExplorerCommand*> m_commands;
};

IFACEMETHODIMP CCommand::EnumSubCommands(IEnumExplorerCommand** commands)
{
    if (!commands)
        return E_POINTER;
    *commands = nullptr;
    if (!m_root)
        return E_NOTIMPL;
    CEnumCommands* enumerator = new (std::nothrow) CEnumCommands();
    if (!enumerator)
        return E_OUTOFMEMORY;
    *commands = enumerator;
    return S_OK;
}

class CClassFactory final : public IClassFactory
{
public:
    CClassFactory() : m_ref(1)
    {
        InterlockedIncrement(&g_refCount);
    }

    IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override
    {
        if (!ppv)
            return E_POINTER;
        *ppv = nullptr;
        if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IClassFactory))
            *ppv = static_cast<IClassFactory*>(this);
        else
            return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }

    IFACEMETHODIMP_(ULONG) AddRef() override
    {
        return (ULONG)InterlockedIncrement(&m_ref);
    }

    IFACEMETHODIMP_(ULONG) Release() override
    {
        ULONG value = (ULONG)InterlockedDecrement(&m_ref);
        if (value == 0)
            delete this;
        return value;
    }

    IFACEMETHODIMP CreateInstance(IUnknown* outer, REFIID riid, void** ppv) override
    {
        if (outer)
            return CLASS_E_NOAGGREGATION;
        if (!ppv)
            return E_POINTER;
        *ppv = nullptr;
        CCommand* command = new (std::nothrow) CCommand(true, L"SmartZip", nullptr);
        if (!command)
            return E_OUTOFMEMORY;
        HRESULT hr = command->QueryInterface(riid, ppv);
        command->Release();
        return hr;
    }

    IFACEMETHODIMP LockServer(BOOL lock) override
    {
        if (lock)
            InterlockedIncrement(&g_refCount);
        else
            InterlockedDecrement(&g_refCount);
        return S_OK;
    }

private:
    ~CClassFactory()
    {
        InterlockedDecrement(&g_refCount);
    }

    LONG m_ref;
};

STDAPI DllGetClassObject(REFCLSID clsid, REFIID riid, void** ppv)
{
    if (!ppv)
        return E_POINTER;
    *ppv = nullptr;
    if (!IsEqualCLSID(clsid, CLSID_SmartZipCommand))
        return CLASS_E_CLASSNOTAVAILABLE;
    CClassFactory* factory = new (std::nothrow) CClassFactory();
    if (!factory)
        return E_OUTOFMEMORY;
    HRESULT hr = factory->QueryInterface(riid, ppv);
    factory->Release();
    return hr;
}

STDAPI DllCanUnloadNow()
{
    return g_refCount == 0 ? S_OK : S_FALSE;
}

BOOL APIENTRY DllMain(HMODULE module, DWORD reason, LPVOID)
{
    if (reason == DLL_PROCESS_ATTACH)
    {
        g_module = module;
        DisableThreadLibraryCalls(module);
        wchar_t path[MAX_PATH] = {};
        if (GetModuleFileNameW(module, path, MAX_PATH))
        {
            wcscpy_s(g_smartZip, path);
            wchar_t* slash = wcsrchr(g_smartZip, L'\\');
            if (slash)
            {
                *slash = 0;
                wcscat_s(g_smartZip, L"\\SmartZip.exe");
                swprintf_s(g_icon, L"%s,0", g_smartZip);
            }
        }
    }
    return TRUE;
}