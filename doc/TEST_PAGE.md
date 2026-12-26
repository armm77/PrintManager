# Test page

The **Test** button of the Printers window prints a page of PrintManager's own,
`Resources/TestPage.ps`, with the details of the printer added by `PMTestPage`:
a frame around what the printer can reach, greys, the primary colours, letters
of several sizes, fine lines and a rule of 10 cm.

- It is PostScript: a PostScript printer takes it with CUPS alone. For the
  others CUPS has to convert it, which needs the package `cups-filters`.
- A raw queue does not convert anything: it is only of use there if the printer
  takes PostScript.
- It is sent straight to CUPS, with `cupsPrintFile2()`: any user may print, so
  `printmanagerd` takes no part.
- The page is written in a temporary file, deleted as soon as CUPS has it. Of
  the address of the printer it shows only the host.
