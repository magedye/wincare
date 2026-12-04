#requires -Version 5.1
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Engine.psm1') -DisableNameChecking -ErrorAction Stop

function Open-WinCareCustodyFile {
    param([string]$Path,[switch]$Delete,[switch]$AllowMove)
    $path=Resolve-WinCareLocalPath -Path $Path
    $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($path))
    if ($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -ne 'NTFS') { throw 'Select a custody file on a fixed local NTFS volume.' }
    if (-not ('WinCare.CustodyFile' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace WinCare {
    public static class CustodyFile {
        [StructLayout(LayoutKind.Sequential)]
        public struct BasicInfo {
            public long CreationTime;
            public long LastAccessTime;
            public long LastWriteTime;
            public long ChangeTime;
            public uint FileAttributes;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct StandardInfo {
            public long AllocationSize;
            public long EndOfFile;
            public uint NumberOfLinks;
            public byte DeletePending;
            public byte Directory;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct FileIdInfo {
            public ulong Volume;
            public ulong Low;
            public ulong High;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security,
            uint creation, uint attributes, IntPtr template);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandle(SafeFileHandle file, StringBuilder path, uint capacity, uint flags);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind, out BasicInfo info, uint size);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind, out StandardInfo info, uint size);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind, out FileIdInfo info, uint size);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int kind, IntPtr info, uint size);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetFileInformationByHandle(SafeFileHandle file, int kind, ref byte delete, uint size);

        public static SafeFileHandle Open(string path, bool forDeletion, bool allowMove) {
            const uint read = 0x80000000, delete = 0x00010000, openExisting = 3, openReparsePoint = 0x00200000;
            const uint shareDelete = 4;
            var file = CreateFile(path, read | (forDeletion ? delete : 0), allowMove ? shareDelete : 0, IntPtr.Zero, openExisting, openReparsePoint, IntPtr.Zero);
            if (file.IsInvalid) {
                int error = Marshal.GetLastWin32Error();
                file.Dispose();
                throw new Win32Exception(error);
            }
            try {
                var actual = new StringBuilder(path.Length + 32);
                uint size = GetFinalPathNameByHandle(file, actual, (uint)actual.Capacity, 0);
                if (size == 0 || size >= actual.Capacity || !String.Equals(actual.ToString(), @"\\?\" + path, StringComparison.OrdinalIgnoreCase))
                    throw new IOException("The open file has a different path.");
                var unsafeAttributes = FileAttributes.ReparsePoint | FileAttributes.Offline | FileAttributes.Encrypted |
                    FileAttributes.System | FileAttributes.ReadOnly | FileAttributes.SparseFile | FileAttributes.Compressed;
                BasicInfo basic;
                if (!GetFileInformationByHandleEx(file, 0, out basic, (uint)Marshal.SizeOf(typeof(BasicInfo))))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if (((FileAttributes)basic.FileAttributes & unsafeAttributes) != 0)
                    throw new IOException("The file has unsupported attributes.");
                var standard = GetStandardInfo(file);
                if (standard.NumberOfLinks != 1 || standard.DeletePending != 0 || standard.Directory != 0)
                    throw new IOException("The file is not a single-link regular file.");
                VerifySingleDataStream(file);
                return file;
            } catch {
                file.Dispose();
                throw;
            }
        }

        private static void VerifySingleDataStream(SafeFileHandle file) {
            const int bufferSize = 4096, streamNameOffset = 24;
            IntPtr buffer = Marshal.AllocHGlobal(bufferSize);
            try {
                if (!GetFileInformationByHandleEx(file, 7, buffer, bufferSize))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if (Marshal.ReadInt32(buffer) != 0 || Marshal.ReadInt32(buffer, 4) != 14 ||
                    Marshal.PtrToStringUni(IntPtr.Add(buffer, streamNameOffset), 7) != "::$DATA")
                    throw new IOException("The file has additional or unsupported data streams.");
            } finally {
                Marshal.FreeHGlobal(buffer);
            }
        }

        public static StandardInfo GetStandardInfo(SafeFileHandle file) {
            StandardInfo result;
            if (!GetFileInformationByHandleEx(file, 1, out result, (uint)Marshal.SizeOf(typeof(StandardInfo))))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            return result;
        }

        public static string GetIdentity(SafeFileHandle file) {
            FileIdInfo result;
            if (!GetFileInformationByHandleEx(file, 18, out result, (uint)Marshal.SizeOf(typeof(FileIdInfo))))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            return String.Format("{0:x16}{1:x16}{2:x16}", result.Volume, result.High, result.Low);
        }

        public static void MarkForRemoval(SafeFileHandle file) {
            byte delete = 1;
            if (!SetFileInformationByHandle(file, 4, ref delete, 1))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
    }
}
'@
    }
    return [WinCare.CustodyFile]::Open($path,$Delete.IsPresent,$AllowMove.IsPresent)
}

Export-ModuleMember -Function Open-WinCareCustodyFile
