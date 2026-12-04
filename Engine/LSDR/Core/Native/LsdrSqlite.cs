// LSDR SQLite Managed Adapter (MIT License)
// Thin, zero-dependency .NET 4.0 AnyCPU wrapper over Microsoft Windows built-in winsqlite3.dll.
// Uses DllImportSearchPath.System32 to bind exclusively to the OS-provided System32\winsqlite3.dll.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace Lsdr.Sqlite
{
    public sealed class SqliteException : Exception
    {
        public int ErrorCode { get; private set; }

        public SqliteException(int errorCode, string message)
            : base(message)
        {
            ErrorCode = errorCode;
        }
    }

    internal static class NativeWinSqlite
    {
        public const int SQLITE_OK = 0;
        public const int SQLITE_ROW = 100;
        public const int SQLITE_DONE = 101;

        public const int SQLITE_OPEN_READONLY = 0x00000001;
        public const int SQLITE_OPEN_READWRITE = 0x00000002;
        public const int SQLITE_OPEN_CREATE = 0x00000004;
        public const int SQLITE_OPEN_FULLMUTEX = 0x00010000;

        public const int SQLITE_INTEGER = 1;
        public const int SQLITE_FLOAT = 2;
        public const int SQLITE_TEXT = 3;
        public const int SQLITE_BLOB = 4;
        public const int SQLITE_NULL = 5;

        public static readonly IntPtr SQLITE_TRANSIENT = new IntPtr(-1);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern IntPtr sqlite3_libversion();

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_open_v2(byte[] filename, out IntPtr ppDb, int flags, IntPtr zVfs);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_close_v2(IntPtr db);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_busy_timeout(IntPtr db, int ms);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern IntPtr sqlite3_errmsg(IntPtr db);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_changes(IntPtr db);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern long sqlite3_last_insert_rowid(IntPtr db);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_prepare_v2(IntPtr db, byte[] zSql, int nByte, out IntPtr ppStmt, out IntPtr pzTail);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_step(IntPtr pStmt);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_finalize(IntPtr pStmt);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_bind_parameter_index(IntPtr pStmt, byte[] zName);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_bind_null(IntPtr pStmt, int idx);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_bind_int64(IntPtr pStmt, int idx, long value);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_bind_double(IntPtr pStmt, int idx, double value);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_bind_text(IntPtr pStmt, int idx, byte[] value, int nBytes, IntPtr destructor);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_bind_blob(IntPtr pStmt, int idx, byte[] value, int nBytes, IntPtr destructor);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_column_count(IntPtr pStmt);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern IntPtr sqlite3_column_name(IntPtr pStmt, int iCol);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_column_type(IntPtr pStmt, int iCol);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern long sqlite3_column_int64(IntPtr pStmt, int iCol);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern double sqlite3_column_double(IntPtr pStmt, int iCol);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern IntPtr sqlite3_column_text(IntPtr pStmt, int iCol);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern IntPtr sqlite3_column_blob(IntPtr pStmt, int iCol);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_column_bytes(IntPtr pStmt, int iCol);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern IntPtr sqlite3_backup_init(IntPtr pDest, byte[] zDestName, IntPtr pSource, byte[] zSourceName);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_backup_step(IntPtr pBackup, int nPage);

        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        [DllImport("winsqlite3.dll", CallingConvention = CallingConvention.StdCall)]
        public static extern int sqlite3_backup_finish(IntPtr pBackup);

        public static byte[] ToUtf8NullTerminated(string text)
        {
            if (text == null) return new byte[] { 0 };
            int count = Encoding.UTF8.GetByteCount(text);
            byte[] buf = new byte[count + 1];
            Encoding.UTF8.GetBytes(text, 0, text.Length, buf, 0);
            buf[count] = 0;
            return buf;
        }

        public static string FromUtf8Ptr(IntPtr ptr, int byteCount)
        {
            if (ptr == IntPtr.Zero) return null;
            if (byteCount <= 0) return string.Empty;
            byte[] buf = new byte[byteCount];
            Marshal.Copy(ptr, buf, 0, byteCount);
            return Encoding.UTF8.GetString(buf);
        }

        public static string FromNullTerminatedUtf8Ptr(IntPtr ptr)
        {
            if (ptr == IntPtr.Zero) return null;
            int len = 0;
            while (Marshal.ReadByte(ptr, len) != 0) len++;
            return FromUtf8Ptr(ptr, len);
        }
    }

    public sealed class SqliteConnection : IDisposable
    {
        private IntPtr _db;
        private bool _disposed;

        public string DatabasePath { get; private set; }
        public bool IsReadOnly { get; private set; }

        public static string GetLibraryVersion()
        {
            return NativeWinSqlite.FromNullTerminatedUtf8Ptr(NativeWinSqlite.sqlite3_libversion()) ?? string.Empty;
        }

        public SqliteConnection(string databasePath, bool readOnly = false, int busyTimeoutMs = 5000)
        {
            if (string.IsNullOrWhiteSpace(databasePath))
                throw new ArgumentException("Database path is required.", "databasePath");

            DatabasePath = databasePath;
            IsReadOnly = readOnly;

            int flags = readOnly
                ? (NativeWinSqlite.SQLITE_OPEN_READONLY | NativeWinSqlite.SQLITE_OPEN_FULLMUTEX)
                : (NativeWinSqlite.SQLITE_OPEN_READWRITE | NativeWinSqlite.SQLITE_OPEN_CREATE | NativeWinSqlite.SQLITE_OPEN_FULLMUTEX);

            int rc = NativeWinSqlite.sqlite3_open_v2(NativeWinSqlite.ToUtf8NullTerminated(databasePath), out _db, flags, IntPtr.Zero);
            if (rc != NativeWinSqlite.SQLITE_OK)
            {
                string msg = _db != IntPtr.Zero ? GetErrorMessage() : "sqlite3_open_v2 failed.";
                if (_db != IntPtr.Zero)
                {
                    NativeWinSqlite.sqlite3_close_v2(_db);
                    _db = IntPtr.Zero;
                }
                throw new SqliteException(rc, "SQLite open failed (" + rc + "): " + msg);
            }

            try
            {
                NativeWinSqlite.sqlite3_busy_timeout(_db, Math.Max(250, busyTimeoutMs));
                ExecuteNonQuery("PRAGMA foreign_keys = ON;", null);
                if (!readOnly)
                {
                    ExecuteNonQuery("PRAGMA journal_mode = WAL;", null);
                    ExecuteNonQuery("PRAGMA synchronous = NORMAL;", null);
                }
            }
            catch
            {
                if (_db != IntPtr.Zero)
                {
                    NativeWinSqlite.sqlite3_close_v2(_db);
                    _db = IntPtr.Zero;
                }
                throw;
            }
        }

        private void EnsureOpen()
        {
            if (_disposed || _db == IntPtr.Zero)
                throw new ObjectDisposedException("SqliteConnection");
        }

        private string GetErrorMessage()
        {
            if (_db == IntPtr.Zero) return "Database handle is closed.";
            return NativeWinSqlite.FromNullTerminatedUtf8Ptr(NativeWinSqlite.sqlite3_errmsg(_db)) ?? "Unknown SQLite error.";
        }

        private IntPtr Prepare(string sql, IDictionary parameters)
        {
            EnsureOpen();
            byte[] sqlBytes = Encoding.UTF8.GetBytes(sql);
            IntPtr stmt;
            IntPtr tail;
            int rc = NativeWinSqlite.sqlite3_prepare_v2(_db, sqlBytes, sqlBytes.Length, out stmt, out tail);
            if (rc != NativeWinSqlite.SQLITE_OK)
            {
                throw new SqliteException(rc, "SQLite prepare failed (" + rc + "): " + GetErrorMessage());
            }

            if (parameters != null)
            {
                try
                {
                    foreach (DictionaryEntry entry in parameters)
                    {
                        string key = Convert.ToString(entry.Key);
                        if (string.IsNullOrEmpty(key)) continue;
                        string paramName = (key[0] == '@' || key[0] == '$' || key[0] == ':') ? key : ("@" + key);
                        int idx = NativeWinSqlite.sqlite3_bind_parameter_index(stmt, NativeWinSqlite.ToUtf8NullTerminated(paramName));
                        if (idx <= 0) continue;

                        object val = entry.Value;
                        int bindRc;
                        if (val == null || val is DBNull)
                        {
                            bindRc = NativeWinSqlite.sqlite3_bind_null(stmt, idx);
                        }
                        else if (val is bool)
                        {
                            bindRc = NativeWinSqlite.sqlite3_bind_int64(stmt, idx, ((bool)val) ? 1L : 0L);
                        }
                        else if (val is sbyte || val is byte || val is short || val is ushort || val is int || val is uint || val is long)
                        {
                            bindRc = NativeWinSqlite.sqlite3_bind_int64(stmt, idx, Convert.ToInt64(val));
                        }
                        else if (val is float || val is double || val is decimal)
                        {
                            bindRc = NativeWinSqlite.sqlite3_bind_double(stmt, idx, Convert.ToDouble(val));
                        }
                        else if (val is byte[])
                        {
                            byte[] blob = (byte[])val;
                            bindRc = NativeWinSqlite.sqlite3_bind_blob(stmt, idx, blob, blob.Length, NativeWinSqlite.SQLITE_TRANSIENT);
                        }
                        else
                        {
                            byte[] utf8 = Encoding.UTF8.GetBytes(Convert.ToString(val));
                            bindRc = NativeWinSqlite.sqlite3_bind_text(stmt, idx, utf8, utf8.Length, NativeWinSqlite.SQLITE_TRANSIENT);
                        }

                        if (bindRc != NativeWinSqlite.SQLITE_OK)
                        {
                            throw new SqliteException(bindRc, "SQLite bind failed for " + paramName + " (" + bindRc + "): " + GetErrorMessage());
                        }
                    }
                }
                catch
                {
                    NativeWinSqlite.sqlite3_finalize(stmt);
                    throw;
                }
            }

            return stmt;
        }

        public int ExecuteNonQuery(string sql, IDictionary parameters)
        {
            IntPtr stmt = Prepare(sql, parameters);
            try
            {
                int rc;
                do
                {
                    rc = NativeWinSqlite.sqlite3_step(stmt);
                } while (rc == NativeWinSqlite.SQLITE_ROW);

                if (rc != NativeWinSqlite.SQLITE_DONE)
                {
                    throw new SqliteException(rc, "SQLite step failed (" + rc + "): " + GetErrorMessage());
                }
                return NativeWinSqlite.sqlite3_changes(_db);
            }
            finally
            {
                NativeWinSqlite.sqlite3_finalize(stmt);
            }
        }

        public object ExecuteScalar(string sql, IDictionary parameters)
        {
            List<Dictionary<string, object>> rows = Query(sql, parameters);
            if (rows.Count == 0) return null;
            foreach (KeyValuePair<string, object> kv in rows[0])
            {
                return kv.Value;
            }
            return null;
        }

        public List<Dictionary<string, object>> Query(string sql, IDictionary parameters)
        {
            IntPtr stmt = Prepare(sql, parameters);
            List<Dictionary<string, object>> rows = new List<Dictionary<string, object>>();
            try
            {
                int colCount = NativeWinSqlite.sqlite3_column_count(stmt);
                string[] colNames = new string[colCount];
                for (int i = 0; i < colCount; i++)
                {
                    colNames[i] = NativeWinSqlite.FromNullTerminatedUtf8Ptr(NativeWinSqlite.sqlite3_column_name(stmt, i)) ?? ("col" + i);
                }

                while (true)
                {
                    int rc = NativeWinSqlite.sqlite3_step(stmt);
                    if (rc == NativeWinSqlite.SQLITE_DONE) break;
                    if (rc != NativeWinSqlite.SQLITE_ROW)
                    {
                        throw new SqliteException(rc, "SQLite query step failed (" + rc + "): " + GetErrorMessage());
                    }

                    Dictionary<string, object> row = new Dictionary<string, object>(colCount, StringComparer.OrdinalIgnoreCase);
                    for (int i = 0; i < colCount; i++)
                    {
                        int colType = NativeWinSqlite.sqlite3_column_type(stmt, i);
                        object val;
                        switch (colType)
                        {
                            case NativeWinSqlite.SQLITE_INTEGER:
                                val = NativeWinSqlite.sqlite3_column_int64(stmt, i);
                                break;
                            case NativeWinSqlite.SQLITE_FLOAT:
                                val = NativeWinSqlite.sqlite3_column_double(stmt, i);
                                break;
                            case NativeWinSqlite.SQLITE_TEXT:
                                val = NativeWinSqlite.FromUtf8Ptr(NativeWinSqlite.sqlite3_column_text(stmt, i), NativeWinSqlite.sqlite3_column_bytes(stmt, i));
                                break;
                            case NativeWinSqlite.SQLITE_BLOB:
                                int len = NativeWinSqlite.sqlite3_column_bytes(stmt, i);
                                byte[] blob = new byte[len];
                                if (len > 0) Marshal.Copy(NativeWinSqlite.sqlite3_column_blob(stmt, i), blob, 0, len);
                                val = blob;
                                break;
                            default:
                                val = null;
                                break;
                        }
                        row[colNames[i]] = val;
                    }
                    rows.Add(row);
                }
                return rows;
            }
            finally
            {
                NativeWinSqlite.sqlite3_finalize(stmt);
            }
        }

        public void BeginImmediate()
        {
            ExecuteNonQuery("BEGIN IMMEDIATE;", null);
        }

        public void Commit()
        {
            ExecuteNonQuery("COMMIT;", null);
        }

        public void Rollback()
        {
            ExecuteNonQuery("ROLLBACK;", null);
        }

        public void BackupTo(string destinationPath)
        {
            EnsureOpen();
            if (string.IsNullOrWhiteSpace(destinationPath))
                throw new ArgumentException("Destination path is required.", "destinationPath");

            IntPtr destDb;
            int flags = NativeWinSqlite.SQLITE_OPEN_READWRITE | NativeWinSqlite.SQLITE_OPEN_CREATE | NativeWinSqlite.SQLITE_OPEN_FULLMUTEX;
            int rc = NativeWinSqlite.sqlite3_open_v2(NativeWinSqlite.ToUtf8NullTerminated(destinationPath), out destDb, flags, IntPtr.Zero);
            if (rc != NativeWinSqlite.SQLITE_OK)
            {
                if (destDb != IntPtr.Zero) NativeWinSqlite.sqlite3_close_v2(destDb);
                throw new SqliteException(rc, "SQLite backup target open failed (" + rc + ").");
            }

            try
            {
                IntPtr backup = NativeWinSqlite.sqlite3_backup_init(
                    destDb, NativeWinSqlite.ToUtf8NullTerminated("main"),
                    _db, NativeWinSqlite.ToUtf8NullTerminated("main"));
                if (backup == IntPtr.Zero)
                {
                    throw new SqliteException(-1, "SQLite backup initialization failed.");
                }

                try
                {
                    int stepRc = NativeWinSqlite.sqlite3_backup_step(backup, -1);
                    if (stepRc != NativeWinSqlite.SQLITE_DONE)
                    {
                        throw new SqliteException(stepRc, "SQLite backup step failed (" + stepRc + ").");
                    }
                }
                finally
                {
                    int finishRc = NativeWinSqlite.sqlite3_backup_finish(backup);
                    if (finishRc != NativeWinSqlite.SQLITE_OK)
                    {
                        throw new SqliteException(finishRc, "SQLite backup finish failed (" + finishRc + ").");
                    }
                }
            }
            finally
            {
                NativeWinSqlite.sqlite3_close_v2(destDb);
            }
        }

        public void Dispose()
        {
            if (!_disposed)
            {
                _disposed = true;
                if (_db != IntPtr.Zero)
                {
                    NativeWinSqlite.sqlite3_close_v2(_db);
                    _db = IntPtr.Zero;
                }
            }
        }
    }
}
