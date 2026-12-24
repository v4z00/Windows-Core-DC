using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Security.Cryptography.X509Certificates;

internal static class MsiAuthenticode
{
    private const string Crypt32 = "crypt32.dll";
    private const string IndirectDataOid = "1.3.6.1.4.1.311.2.1.4";
    private const string Sha256Oid = "2.16.840.1.101.3.4.2.1";
    private const string CodeSigningOid = "1.3.6.1.5.5.7.3.3";
    private const uint Encoding = 0x10001;
    private const uint AllocateDecodeBuffer = 0x8000;
    private const uint RsaAesProvider = 24;
    private const uint VerifyContext = 0xf0000000;

    [StructLayout(LayoutKind.Sequential)]
    private struct Blob
    {
        internal uint Size;
        internal IntPtr Bytes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Algorithm
    {
        internal IntPtr Oid;
        internal Blob Parameters;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IndirectData
    {
        internal IntPtr AttributeOid;
        internal Blob AttributeValue;
        internal Algorithm DigestAlgorithm;
        internal Blob Digest;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Subject
    {
        internal uint Size;
        internal IntPtr SubjectType;
        internal IntPtr File;
        internal IntPtr FileName;
        internal IntPtr DisplayName;
        internal uint Reserved1;
        internal uint InternalVersion;
        internal IntPtr Provider;
        internal Algorithm DigestAlgorithm;
        internal uint Flags;
        internal uint EncodingType;
        internal uint Reserved2;
        internal uint CapiSettings;
        internal uint SecuritySettings;
        internal uint MessageIndex;
        internal uint UnionChoice;
        internal IntPtr Union;
        internal IntPtr ClientData;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Dispatch
    {
        internal uint Size;
        internal IntPtr Reserved;
        internal IntPtr Get;
        internal IntPtr Put;
        internal IntPtr Create;
        internal IntPtr Verify;
        internal IntPtr Remove;
    }

    [DllImport(Crypt32, CharSet = CharSet.Unicode, ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptSIPRetrieveSubjectGuid(string fileName, IntPtr file, out Guid subjectType);

    [DllImport(Crypt32, ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptSIPLoad(ref Guid subjectType, uint flags, ref Dispatch dispatch);

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private delegate bool GetSignedData(ref Subject subject, out uint encoding, uint index, ref uint size, [Out] byte[] signature);

    [DllImport(Crypt32, CharSet = CharSet.Ansi, ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptDecodeObjectEx(
        uint encoding, string structureType, byte[] encoded, uint encodedSize, uint flags,
        IntPtr decodeParameters, out IntPtr decoded, ref uint size);

    [UnmanagedFunctionPointer(CallingConvention.Winapi, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private delegate bool VerifyIndirectData(ref Subject subject, IntPtr indirectData);

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern IntPtr LocalFree(IntPtr buffer);

    [DllImport("advapi32.dll", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptAcquireContextW(out IntPtr provider, string container, string providerName,
        uint providerType, uint flags);

    [DllImport("advapi32.dll", ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptReleaseContext(IntPtr provider, uint flags);

    internal static void Verify(string path, string certificateHash, string receiptThumbprint)
    {
        string fullPath = Path.GetFullPath(path);
        if (!String.Equals(Path.GetExtension(fullPath), ".msi", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Authenticode verification requires an MSI.");
        Guid type;
        if (!CryptSIPRetrieveSubjectGuid(fullPath, IntPtr.Zero, out type))
            throw new InvalidDataException("Windows could not identify the MSI signature provider.");
        var dispatch = new Dispatch { Size = (uint)Marshal.SizeOf(typeof(Dispatch)) };
        if (!CryptSIPLoad(ref type, 0, ref dispatch) || dispatch.Get == IntPtr.Zero || dispatch.Verify == IntPtr.Zero)
            throw new InvalidDataException("Windows could not load the MSI signature provider.");
        var get = (GetSignedData)Marshal.GetDelegateForFunctionPointer(dispatch.Get, typeof(GetSignedData));
        var verify = (VerifyIndirectData)Marshal.GetDelegateForFunctionPointer(dispatch.Verify, typeof(VerifyIndirectData));

        var subject = new Subject
        {
            Size = (uint)Marshal.SizeOf(typeof(Subject)),
            File = new IntPtr(-1),
            EncodingType = Encoding
        };
        IntPtr indirect = IntPtr.Zero;
        try
        {
            subject.SubjectType = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(Guid)));
            Marshal.StructureToPtr(type, subject.SubjectType, false);
            subject.FileName = Marshal.StringToHGlobalUni(fullPath);
            uint size = 0;
            uint encoding;
            if (!get(ref subject, out encoding, 0, ref size, null) || size == 0 || size > 1024 * 1024)
                throw new InvalidDataException("No valid embedded MSI signature was found.");
            var bytes = new byte[size];
            if (!get(ref subject, out encoding, 0, ref size, bytes) || size == 0 || size > bytes.Length)
                throw new InvalidDataException("Could not read the embedded MSI signature.");
            if (size != bytes.Length)
                Array.Resize(ref bytes, (int)size);
            var cms = new SignedCms();
            cms.Decode(bytes);
            if (cms.Detached || cms.SignerInfos.Count != 1 || cms.ContentInfo.ContentType.Value != IndirectDataOid)
                throw new InvalidDataException("Expected one embedded Authenticode signer.");
            SignerInfo signer = cms.SignerInfos[0];
            using (X509Certificate2 certificate = signer.Certificate)
            {
                if (certificate == null || !HasCodeSigningEku(certificate) || signer.DigestAlgorithm.Value != Sha256Oid)
                    throw new InvalidDataException("The MSI signature requires a SHA-256 code-signing certificate.");
                string actual;
                using (SHA256 sha256 = SHA256.Create())
                    actual = BitConverter.ToString(sha256.ComputeHash(certificate.RawData)).Replace("-", "");
                if (!String.Equals(actual, certificateHash, StringComparison.OrdinalIgnoreCase)
                    || !String.Equals(certificate.Thumbprint, receiptThumbprint, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("The MSI signer does not match the release policy and receipt.");
                signer.CheckSignature(true);
            }

            var contents = cms.ContentInfo.Content;
            uint decodedSize = 0;
            if (!CryptDecodeObjectEx(Encoding, IndirectDataOid, contents, (uint)contents.Length, AllocateDecodeBuffer,
                IntPtr.Zero, out indirect, ref decodedSize))
                throw new InvalidDataException("Invalid Authenticode signed file digest.");
            var signed = (IndirectData)Marshal.PtrToStructure(indirect, typeof(IndirectData));
            if (Marshal.PtrToStringAnsi(signed.DigestAlgorithm.Oid) != Sha256Oid || signed.Digest.Size != 32)
                throw new InvalidDataException("The Authenticode file digest must use SHA-256.");
            // The MSI SIP uses CryptoAPI through this context. Legacy default
            // providers may not implement CALG_SHA_256.
            if (!CryptAcquireContextW(out subject.Provider, null, null, RsaAesProvider, VerifyContext))
                throw new InvalidDataException("Windows could not create a SHA-256 verification context.");
            subject.DigestAlgorithm = signed.DigestAlgorithm;
            if (!verify(ref subject, indirect))
                throw new InvalidDataException("Windows rejected the embedded Authenticode file digest ("
                    + Marshal.GetLastWin32Error() + ").");
        }
        finally
        {
            if (subject.Provider != IntPtr.Zero)
                CryptReleaseContext(subject.Provider, 0);
            if (indirect != IntPtr.Zero)
                LocalFree(indirect);
            Marshal.FreeHGlobal(subject.FileName);
            Marshal.FreeHGlobal(subject.SubjectType);
        }
    }

    private static bool HasCodeSigningEku(X509Certificate2 certificate)
    {
        foreach (X509Extension extension in certificate.Extensions)
        {
            var extended = extension as X509EnhancedKeyUsageExtension;
            if (extended != null)
                foreach (Oid use in extended.EnhancedKeyUsages)
                    if (use.Value == CodeSigningOid)
                        return true;
        }
        return false;
    }
}
