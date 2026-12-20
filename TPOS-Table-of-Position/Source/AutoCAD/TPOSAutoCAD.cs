// TPOS hole-position table source for the Autodesk AutoCAD managed API.
// Build against the AcMgd/AcDbMgd assemblies from the selected AutoCAD installation.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Autodesk.AutoCAD.ApplicationServices;
using Autodesk.AutoCAD.DatabaseServices;
using Autodesk.AutoCAD.EditorInput;
using Autodesk.AutoCAD.GraphicsInterface;
using Autodesk.AutoCAD.Geometry;
using Autodesk.AutoCAD.Runtime;
using Autodesk.AutoCAD.Colors;
using CadApplication = Autodesk.AutoCAD.ApplicationServices.Application;

namespace TPOSDialogAddin
{
    public sealed class TposCommands
    {
        private static TposForm _form;

        [CommandMethod("TPOSUI")]
        public void ShowPositionDialog()
        {
            if (_form != null && !_form.IsDisposed)
            {
                if (!_form.Visible) _form.Show();
                _form.Activate();
                return;
            }

            _form = new TposForm();
            CadApplication.ShowModelessDialog(_form);
        }
    }

    internal sealed class HoleRecord
    {
        public ObjectId Id;
        public Point3d Center;
        public double Radius;
        public double X;
        public double Y;
        public string Tag;
    }

    internal sealed class TposTableJig : DrawJig
    {
        private readonly Database _database;
        private readonly List<HoleRecord> _holes;
        private readonly double[] _widths;
        private readonly double _textHeight;
        private readonly double _rowHeight;
        private readonly int _precision;
        private readonly bool _includeRemark;
        private readonly bool _includePositionTitle;
        private readonly bool _includeColumnHeaders;
        private readonly bool _bottomToTop;
        private readonly Vector3d _xAxis;
        private readonly Vector3d _yAxis;
        private Point3d _point;

        public TposTableJig(Database database, List<HoleRecord> holes, double[] widths,
            double textHeight, double rowHeight, int precision, bool includeRemark,
            bool includePositionTitle, bool includeColumnHeaders, bool bottomToTop,
            Matrix3d tableFrameUcsToWcs)
        {
            _database = database;
            _holes = holes;
            _widths = widths;
            _textHeight = textHeight;
            _rowHeight = rowHeight;
            _precision = precision;
            _includeRemark = includeRemark;
            _includePositionTitle = includePositionTitle;
            _includeColumnHeaders = includeColumnHeaders;
            _bottomToTop = bottomToTop;
            _xAxis = Vector3d.XAxis.TransformBy(tableFrameUcsToWcs).GetNormal();
            _yAxis = Vector3d.YAxis.TransformBy(tableFrameUcsToWcs).GetNormal();
            _point = Point3d.Origin;
        }

        public Point3d InsertionPoint { get { return _point; } }

        protected override SamplerStatus Sampler(JigPrompts prompts)
        {
            var options = new JigPromptPointOptions("\nPlace table; preview follows cursor: ");
            PromptPointResult result = prompts.AcquirePoint(options);
            if (result.Status != PromptStatus.OK) return SamplerStatus.Cancel;
            // JigPrompts.AcquirePoint supplies its cursor point in WCS. Do not
            // apply the UCS-to-WCS transform here or it offsets the preview.
            Point3d pointWcs = result.Value;
            if (pointWcs.IsEqualTo(_point)) return SamplerStatus.NoChange;
            _point = pointWcs;
            return SamplerStatus.OK;
        }

        protected override bool WorldDraw(WorldDraw draw)
        {
            WorldGeometry geometry = draw.Geometry;
            int columns = _includeRemark ? 5 : 4;
            int rows = _holes.Count + (_includePositionTitle ? 1 : 0) + (_includeColumnHeaders ? 1 : 0);
            double totalWidth = 0.0;
            for (int c = 0; c < columns; c++) totalWidth += _widths[c];
            Func<double, double, Point3d> at = (x, y) => _point + _xAxis * x + _yAxis * y;

            var previewRows = new List<string[]>();
            var titleRows = new List<bool>();
            if (_includePositionTitle)
            {
                previewRows.Add(new string[columns]);
                titleRows.Add(true);
            }
            if (_includeColumnHeaders)
            {
                previewRows.Add(_includeRemark
                    ? new[] { "No.", "X", "Y", "DIA", "Remark" }
                    : new[] { "No.", "X", "Y", "DIA" });
                titleRows.Add(false);
            }
            foreach (HoleRecord hole in _holes)
            {
                previewRows.Add(_includeRemark
                    ? new[] { hole.Tag, Format(hole.X), Format(hole.Y), Format(hole.Radius * 2.0), "" }
                    : new[] { hole.Tag, Format(hole.X), Format(hole.Y), Format(hole.Radius * 2.0) });
                titleRows.Add(false);
            }

            for (int c = 0; c <= columns; c++)
            {
                double localX = 0.0;
                for (int k = 0; k < c && k < columns; k++) localX += _widths[k];
                if (c == 0 || c == columns)
                {
                    Point3d a = at(localX, _bottomToTop ? 0 : -rows * _rowHeight);
                    Point3d b = at(localX, _bottomToTop ? rows * _rowHeight : 0);
                    using (Line line = new Line(a, b)) geometry.Draw(line);
                }
                else
                {
                    for (int r = 0; r < rows; r++)
                    {
                        if (titleRows[r]) continue; // The native table merges its title across all columns.
                        double y1 = _bottomToTop ? r * _rowHeight : -r * _rowHeight;
                        double y2 = _bottomToTop ? y1 + _rowHeight : y1 - _rowHeight;
                        using (Line line = new Line(at(localX, y1), at(localX, y2))) geometry.Draw(line);
                    }
                }
            }
            for (int r = 0; r <= rows; r++)
            {
                double localY = _bottomToTop ? r * _rowHeight : -r * _rowHeight;
                using (Line line = new Line(at(0, localY), at(totalWidth, localY))) geometry.Draw(line);
            }

            for (int logicalRow = 0; logicalRow < rows; logicalRow++)
            {
                int slot = logicalRow;
                double cy = _bottomToTop ? (slot + 0.5) * _rowHeight : -(slot + 0.5) * _rowHeight;
                if (titleRows[logicalRow])
                {
                    DrawPreviewText(geometry, "Table Of Circle Coordinates",
                        at(totalWidth / 2.0, cy));
                    continue;
                }

                double x = 0.0;
                string[] values = previewRows[logicalRow];
                for (int c = 0; c < columns; c++)
                {
                    double cellWidth = _widths[c];
                    Point3d center = at(x + cellWidth / 2.0, cy);
                    if (!String.IsNullOrEmpty(values[c]))
                        DrawPreviewText(geometry, values[c], center);
                    x += cellWidth;
                }
            }
            return true;
        }

        private string Format(double value)
        {
            return value.ToString("F" + _precision, CultureInfo.InvariantCulture);
        }

        private void DrawPreviewText(WorldGeometry geometry, string value, Point3d center)
        {
            using (DBText text = new DBText())
            {
                text.SetDatabaseDefaults(_database);
                text.TextString = value;
                text.Height = _textHeight;
                text.HorizontalMode = TextHorizontalMode.TextCenter;
                text.VerticalMode = TextVerticalMode.TextVerticalMid;
                text.Position = center;
                text.AlignmentPoint = center;
                text.AdjustAlignment(_database);
                geometry.Draw(text);
            }
        }
    }

    internal sealed class TposForm : Form, IMessageFilter
    {
        private readonly TextBox _originX = new TextBox();
        private readonly TextBox _originY = new TextBox();
        private readonly Button _originButton = new Button();
        private readonly Button _selectCirclesButton = new Button();
        private readonly Button _createTableButton = new Button();
        private readonly Button _closeButton = new Button();
        private readonly TextBox _angle = new TextBox();
        private readonly TextBox _firstGroup = new TextBox();
        private readonly TextBox _tagHeight = new TextBox();
        private readonly TextBox _centerExtension = new TextBox();
        private readonly TextBox _tableHeight = new TextBox();
        private readonly TextBox _rowHeight = new TextBox();
        private readonly ComboBox _precision = new ComboBox();
        private readonly TextBox[] _widths = new TextBox[5];
        private readonly CheckBox _centerMark = new CheckBox();
        private readonly CheckBox _datumSymbol = new CheckBox();
        private readonly CheckBox _datumArrows = new CheckBox();
        private readonly CheckBox _skipConcentric = new CheckBox();
        private CheckBox _remark;
        private readonly RadioButton _seqX = new RadioButton();
        private readonly RadioButton _seqY = new RadioButton();
        private readonly RadioButton _seqSelected = new RadioButton();
        private readonly RadioButton _tableTopDown = new RadioButton();
        private readonly RadioButton _tableBottomUp = new RadioButton();
        private readonly CheckBox _includePositionTitle = new CheckBox();
        private readonly CheckBox _includeColumnHeaders = new CheckBox();
        private readonly Label _circleCount = new Label();
        private readonly Label _status = new Label();
        private Point3d? _origin;
        private Point3d _originUcs = Point3d.Origin;
        private Matrix3d _originUcsToWcs = Matrix3d.Identity;
        private ObjectId[] _circleIds = new ObjectId[0];
        private Control[] _tabSequence = new Control[0];

        public TposForm()
        {
            Text = "Table of Position";
            StartPosition = FormStartPosition.CenterScreen;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = false;
            ClientSize = new Size(690, 500);
            KeyPreview = true;
            Font = new System.Drawing.Font("Segoe UI", 9F);

            BuildPositionGroup();
            BuildTableGroup();

            _createTableButton.Text = "Create Table";
            _createTableButton.SetBounds(444, 454, 112, 30);
            _closeButton.Text = "Close";
            _closeButton.SetBounds(566, 454, 96, 30);
            CancelButton = _closeButton;
            KeyDown += (s, e) => { if (e.KeyCode == Keys.Escape) Close(); };
            _status.SetBounds(18, 458, 410, 24);
            _status.Text = "Select circles, then create the position table.";
            Controls.Add(_status);
            Controls.Add(_createTableButton);
            Controls.Add(_closeButton);
            _createTableButton.Click += (s, e) => CreatePositionTable();
            _closeButton.Click += (s, e) => Close();
            FormClosed += (s, e) => System.Windows.Forms.Application.RemoveMessageFilter(this);
            System.Windows.Forms.Application.AddMessageFilter(this);

            _originX.Text = "0";
            _originY.Text = "0";
            _angle.Text = "0";
            _firstGroup.Text = "";
            _tagHeight.Text = "3.5";
            _centerExtension.Text = "2";
            _tableHeight.Text = "3.5";
            _rowHeight.Text = "8";
            string[] defaultWidths = { "15", "40", "40", "40", "40" };
            for (int i = 0; i < _widths.Length; i++) _widths[i].Text = defaultWidths[i];
            ConfigureTabSequence();
        }

        public bool PreFilterMessage(ref Message message)
        {
            if (!Visible || !ContainsFocus || message.Msg != 0x0100 ||
                message.WParam.ToInt32() != (int)Keys.Tab)
                return false;

            bool forward = (Control.ModifierKeys & Keys.Shift) == 0;
            MoveTabFocus(forward);
            return true;
        }

        protected override bool ProcessDialogKey(Keys keyData)
        {
            if ((keyData & Keys.KeyCode) == Keys.Tab)
            {
                MoveTabFocus((keyData & Keys.Shift) == 0);
                return true;
            }
            return base.ProcessDialogKey(keyData);
        }

        private void MoveTabFocus(bool forward)
        {
            Control focused = FindFocusedControl(this);
            int currentIndex = Array.IndexOf(_tabSequence, focused);
            if (currentIndex < 0)
                currentIndex = Array.FindIndex(_tabSequence, c => c.ContainsFocus);
            if (_tabSequence.Length == 0) return;
            int nextIndex;
            if (currentIndex < 0) nextIndex = forward ? 0 : _tabSequence.Length - 1;
            else nextIndex = (currentIndex + (forward ? 1 : _tabSequence.Length - 1)) % _tabSequence.Length;
            Control target = _tabSequence[nextIndex];
            target.Focus();
            if (!target.Focused && !target.ContainsFocus) target.Select();
            _status.Text = "Tab focus: " + target.AccessibleName;
        }

        private void ConfigureTabSequence()
        {
            _tabSequence = new Control[]
            {
                _originX, _originY, _originButton, _angle, _firstGroup, _tagHeight,
                _centerMark, _centerExtension, _selectCirclesButton, _skipConcentric,
                _datumSymbol, _datumArrows,
                _precision, _tableHeight, _rowHeight,
                _seqX, _seqY, _seqSelected, _tableTopDown, _tableBottomUp,
                _widths[0], _widths[2], _widths[1], _widths[3], _remark, _widths[4],
                _includePositionTitle, _includeColumnHeaders,
                _createTableButton, _closeButton
            };
            string[] labels =
            {
                "Origin X", "Origin Y", "Pick Origin", "Angle", "Starting Tag", "Tag Text",
                "Center Mark", "Center Mark Extension", "Select Circles", "Ignore Larger Concentric Circles",
                "Datum \u00D810", "30 mm X/Y Arrows",
                "Unit / Precision", "Table Text", "Line Spacing",
                "Sequence X+", "Sequence Y+", "Sequence Selected", "Table Top to Bottom", "Table Bottom to Top",
                "No. Width", "Y Width", "X Width", "DIA Width", "Remark", "Remark Width",
                "Position Title", "Column Header Row", "Create Table", "Close"
            };

            for (int i = 0; i < _tabSequence.Length; i++)
            {
                Control control = _tabSequence[i];
                string label = labels[i];
                control.TabStop = true;
                control.TabIndex = i;
                control.AccessibleName = label;
                control.PreviewKeyDown += (s, e) =>
                {
                    if (e.KeyCode == Keys.Tab) e.IsInputKey = true;
                };
                control.KeyDown += (s, e) =>
                {
                    if (e.KeyCode != Keys.Tab) return;
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                    MoveTabFocus((Control.ModifierKeys & Keys.Shift) == 0);
                };
            }
        }

        private static Control FindFocusedControl(Control parent)
        {
            foreach (Control child in parent.Controls)
                if (child.ContainsFocus) return FindFocusedControl(child);
            return parent;
        }

        private void BuildPositionGroup()
        {
            var g = new GroupBox { Text = "Position Spec...", Location = new Point(14, 12), Size = new Size(320, 390) };
            Controls.Add(g);
            AddLabel(g, "Origin X", 18, 34);
            _originX.SetBounds(92, 31, 126, 25); g.Controls.Add(_originX);
            AddLabel(g, "Y", 18, 67);
            _originY.SetBounds(92, 64, 126, 25); g.Controls.Add(_originY);
            _originButton.Text = "Origin";
            _originButton.SetBounds(226, 43, 78, 32);
            _originButton.Click += (s, e) => PickOrigin(); g.Controls.Add(_originButton);

            AddLabel(g, "Angle (deg)", 18, 105);
            _angle.SetBounds(92, 102, 126, 25); g.Controls.Add(_angle);
            AddLabel(g, "Starting Tag", 18, 146);
            _firstGroup.SetBounds(126, 143, 92, 25); g.Controls.Add(_firstGroup);
            AddLabel(g, "Tag Text", 18, 181);
            _tagHeight.SetBounds(126, 178, 92, 25); g.Controls.Add(_tagHeight);
            _centerMark.Text = "Center Mark";
            _centerMark.Checked = true;
            _datumSymbol.Text = "Datum \u00D810";
            _datumSymbol.Checked = true;
            _datumSymbol.SetBounds(18, 330, 112, 24); g.Controls.Add(_datumSymbol);
            _datumArrows.Text = "30 mm X/Y arrows";
            _datumArrows.Checked = true;
            _datumArrows.SetBounds(138, 330, 166, 24); g.Controls.Add(_datumArrows);
            _centerMark.SetBounds(18, 214, 112, 24); g.Controls.Add(_centerMark);
            AddLabel(g, "Extension (mm)", 142, 214);
            _centerExtension.SetBounds(234, 211, 70, 25); g.Controls.Add(_centerExtension);

            _selectCirclesButton.Text = "Select Circles";
            _selectCirclesButton.SetBounds(18, 252, 154, 32);
            _selectCirclesButton.Click += (s, e) => SelectCircles(); g.Controls.Add(_selectCirclesButton);
            _circleCount.SetBounds(184, 258, 120, 24); _circleCount.Text = "0 Circles"; g.Controls.Add(_circleCount);
            _skipConcentric.Text = "Ignore larger concentric circles";
            _skipConcentric.Checked = true;
            _skipConcentric.SetBounds(18, 300, 280, 24); g.Controls.Add(_skipConcentric);
        }

        private void BuildTableGroup()
        {
            var g = new GroupBox { Text = "Table Spec...", Location = new Point(348, 12), Size = new Size(328, 438) };
            Controls.Add(g);
            AddLabel(g, "Unit / Precision", 16, 34);
            _precision.DropDownStyle = ComboBoxStyle.DropDownList;
            _precision.Items.AddRange(new object[] { "0", "0.0", "0.00", "0.000", "0.0000" });
            _precision.SelectedIndex = 2;
            _precision.SetBounds(126, 31, 178, 25); g.Controls.Add(_precision);
            AddLabel(g, "Table Text", 16, 69);
            _tableHeight.SetBounds(126, 66, 178, 25); g.Controls.Add(_tableHeight);
            AddLabel(g, "Line Spacing", 16, 104);
            _rowHeight.SetBounds(126, 101, 178, 25); g.Controls.Add(_rowHeight);

            var seq = new GroupBox { Text = "Sequence", Location = new Point(12, 136), Size = new Size(304, 58) };
            g.Controls.Add(seq);
            _seqX.Text = "X+"; _seqX.Checked = true; _seqX.SetBounds(12, 22, 58, 24);
            _seqY.Text = "Y+"; _seqY.SetBounds(88, 22, 58, 24);
            _seqSelected.Text = "Selected"; _seqSelected.SetBounds(164, 22, 92, 24);
            seq.Controls.AddRange(new Control[] { _seqX, _seqY, _seqSelected });

            var direction = new GroupBox { Text = "Table Order", Location = new Point(12, 201), Size = new Size(304, 48) };
            g.Controls.Add(direction);
            _tableTopDown.Text = "Top to bottom"; _tableTopDown.Checked = true; _tableTopDown.SetBounds(12, 18, 124, 24);
            _tableBottomUp.Text = "Bottom to top"; _tableBottomUp.SetBounds(150, 18, 132, 24);
            direction.Controls.AddRange(new Control[] { _tableTopDown, _tableBottomUp });

            var widthsGroup = new GroupBox { Text = "Table Width", Location = new Point(12, 254), Size = new Size(304, 184) };
            g.Controls.Add(widthsGroup);
            string[] names = { "No.", "X", "Y", "DIA" };
            Point[] locations = { new Point(12, 22), new Point(12, 57), new Point(148, 22), new Point(148, 57) };
            for (int i = 0; i < names.Length; i++)
            {
                AddLabel(widthsGroup, names[i], locations[i].X, locations[i].Y);
                _widths[i] = new TextBox();
                _widths[i].SetBounds(locations[i].X + 42, locations[i].Y, 78, 25);
                widthsGroup.Controls.Add(_widths[i]);
            }
            _remark = new CheckBox { Text = "Remark", Checked = false };
            _remark.SetBounds(148, 94, 78, 23); widthsGroup.Controls.Add(_remark);
            _widths[4] = new TextBox(); _widths[4].SetBounds(228, 92, 68, 25); widthsGroup.Controls.Add(_widths[4]);
            _includePositionTitle.Text = "Position title";
            _includePositionTitle.Checked = true;
            _includePositionTitle.SetBounds(12, 126, 126, 23);
            widthsGroup.Controls.Add(_includePositionTitle);
            _includeColumnHeaders.Text = "Column header row";
            _includeColumnHeaders.Checked = true;
            _includeColumnHeaders.SetBounds(144, 126, 150, 23);
            widthsGroup.Controls.Add(_includeColumnHeaders);
        }

        private static void AddLabel(Control parent, string text, int x, int y)
        {
            parent.Controls.Add(new Label { Text = text, AutoSize = true, Location = new Point(x, y + 4) });
        }

        private void WithEditor(Action<Editor> action)
        {
            Document doc = CadApplication.DocumentManager.MdiActiveDocument;
            if (doc == null) { SetStatus("No active drawing."); return; }
            bool restore = Visible;
            try
            {
                if (restore) Hide();
                using (doc.LockDocument())
                {
                    action(doc.Editor);
                }
            }
            catch (System.Exception ex)
            {
                SetStatus(ex.Message);
            }
            finally
            {
                if (restore && !IsDisposed) { Show(); Activate(); }
            }
        }

        private void PickOrigin()
        {
            WithEditor(ed =>
            {
                var result = ed.GetPoint("\nSpecify coordinate origin: ");
                if (result.Status != PromptStatus.OK) return;
                Matrix3d ucsToWcs = ed.CurrentUserCoordinateSystem;
                Point3d pickedUcs = result.Value;
                Point3d pickedWcs = pickedUcs.TransformBy(ucsToWcs);
                _originUcs = pickedUcs;
                _originUcsToWcs = ucsToWcs;
                _origin = pickedWcs;
                _originX.Text = pickedUcs.X.ToString("0.###", CultureInfo.InvariantCulture);
                _originY.Text = pickedUcs.Y.ToString("0.###", CultureInfo.InvariantCulture);
                SetStatus("Origin set.");
            });
        }

        private void SelectCircles()
        {
            WithEditor(ed =>
            {
                var options = new PromptSelectionOptions { MessageForAdding = "\nSelect circles for the position table: " };
                var filter = new SelectionFilter(new[] { new TypedValue((int)DxfCode.Start, "CIRCLE") });
                var result = ed.GetSelection(options, filter);
                if (result.Status != PromptStatus.OK) return;
                _circleIds = result.Value.GetObjectIds();
                _circleCount.Text = _circleIds.Length + " Circles";
                SetStatus(_circleIds.Length + " circle(s) selected.");
            });
        }

        private void CreatePositionTable()
        {
            Document doc = CadApplication.DocumentManager.MdiActiveDocument;
            if (doc == null) { SetStatus("No active drawing."); return; }
            try
            {
                if (_circleIds.Length == 0)
                {
                    SelectCircles();
                    if (_circleIds.Length == 0) return;
                }

                string startTag = _firstGroup.Text.Trim().ToUpperInvariant();
                Match startMatch = Regex.Match(startTag, @"^([A-Z]+)[0-9]*$");
                if (!startMatch.Success)
                { SetStatus("Enter a starting tag such as A1, Q1, or Q."); return; }
                string firstGroup = startMatch.Groups[1].Value;

                double originX = ReadNumber(_originX, "Origin X");
                double originY = ReadNumber(_originY, "Origin Y");
                Matrix3d coordinateUcsToWcs = _origin.HasValue
                    ? _originUcsToWcs : doc.Editor.CurrentUserCoordinateSystem;
                Point3d originUcs = new Point3d(originX, originY, _originUcs.Z);
                Point3d origin = originUcs.TransformBy(coordinateUcsToWcs);
                double angle = ReadNumber(_angle, "Angle") * Math.PI / 180.0;
                double tagText = ReadPositive(_tagHeight, "Tag text height");
                double centerExtension = ReadNumber(_centerExtension, "Center mark extension");
                if (centerExtension < 0) throw new ArgumentException("Center mark extension cannot be negative.");
                double tableText = ReadPositive(_tableHeight, "Table text height");
                double rowHeight = ReadPositive(_rowHeight, "Line spacing");
                double[] widths = _widths.Select((t, i) => i == 4 && !_remark.Checked ? 0.1 : ReadPositive(t, "Column width")).ToArray();
                int precision = _precision.SelectedIndex < 0 ? 2 : _precision.SelectedIndex;

                List<HoleRecord> allCircles = ReadCircles(doc, originUcs, coordinateUcsToWcs, angle);
                if (allCircles.Count == 0) { SetStatus("The selected circles are no longer available."); return; }
                List<HoleRecord> centerCircles = LargestCirclePerCenter(allCircles);
                List<HoleRecord> holes = _skipConcentric.Checked
                    ? KeepSmallestConcentricCircle(allCircles)
                    : allCircles;
                holes = GroupAndTagByDiameter(holes, firstGroup);
                if (holes.Count == 0) { SetStatus("No circles remain after concentric-circle filtering."); return; }

                bool restore = Visible;
                if (restore) Hide();
                try
                {
                    using (doc.LockDocument())
                    {
                        // Hide the modeless dialog while collecting editor input and previewing placement.
                        EnsureCenterLinetype(doc.Database);
                        using (Transaction tr = doc.Database.TransactionManager.StartTransaction())
                        {
                            BlockTableRecord space = (BlockTableRecord)tr.GetObject(doc.Database.CurrentSpaceId, OpenMode.ForWrite);
                            ObjectId centerLayer = _centerMark.Checked ? EnsureCenterLayer(doc.Database, tr) : ObjectId.Null;
                            if (_datumSymbol.Checked || _datumArrows.Checked)
                            {
                                ObjectId datumLayer = EnsureDatumLayer(doc.Database, tr);
                                AddDatumMarker(space, tr, origin, angle, coordinateUcsToWcs,
                                    _datumSymbol.Checked, _datumArrows.Checked, datumLayer);
                            }
                            if (_centerMark.Checked)
                            {
                                foreach (HoleRecord centerCircle in centerCircles)
                                    AddCenterMark(space, tr, centerCircle.Center, centerCircle.Radius + centerExtension, centerLayer);
                            }
                            foreach (HoleRecord hole in holes)
                            {
                                Circle circle = tr.GetObject(hole.Id, OpenMode.ForRead) as Circle;
                                if (circle == null) continue;
                                AddTag(space, tr, circle, hole.Tag, tagText);
                            }
                            // Refresh the selected-circle tags and center marks before the user places the table.
                            doc.Editor.Regen();
                            double effectiveRowHeight = Math.Max(rowHeight, tableText * 1.8);
                            bool bottomToTop = _tableBottomUp.Checked;
                            bool includePositionTitle = _includePositionTitle.Checked;
                            bool includeColumnHeaders = _includeColumnHeaders.Checked;
                            var jig = new TposTableJig(doc.Database, holes, widths, tableText,
                                effectiveRowHeight, precision, _remark.Checked, includePositionTitle,
                                includeColumnHeaders, bottomToTop, coordinateUcsToWcs);
                            PromptResult placement = doc.Editor.Drag(jig);
                            if (placement.Status != PromptStatus.OK)
                            {
                                SetStatus("Table placement cancelled.");
                                return;
                            }
                            Point3d insertion = jig.InsertionPoint;
                            int tableRows = holes.Count + (includePositionTitle ? 1 : 0) + (includeColumnHeaders ? 1 : 0);
                            if (bottomToTop)
                                insertion = insertion + Vector3d.YAxis.TransformBy(coordinateUcsToWcs).GetNormal()
                                    * (effectiveRowHeight * tableRows);
                            Table table = BuildNativeTable(doc.Database, holes, widths, tableText,
                                effectiveRowHeight, precision, _remark.Checked, bottomToTop,
                                includePositionTitle, includeColumnHeaders, coordinateUcsToWcs);
                            table.Position = insertion;
                            table.GenerateLayout();
                            space.AppendEntity(table);
                            tr.AddNewlyCreatedDBObject(table, true);
                            tr.Commit();
                            // ZWCAD can defer graphics for newly committed table entities until the next UI event.
                            doc.Editor.Regen();
                        }
                    }
                }
                finally
                {
                    // Return to the dialog after placement or after cancelling an editor pick.
                    if (restore && !IsDisposed) { Show(); Activate(); }
                }
                SetStatus("Created " + holes.Count + " position(s), grouped by diameter.");
            }
            catch (System.Exception ex)
            {
                SetStatus("Could not create table: " + ex.Message);
            }
        }

        private List<HoleRecord> ReadCircles(Document doc, Point3d originUcs,
            Matrix3d ucsToWcs, double angle)
        {
            var output = new List<HoleRecord>();
            double c = Math.Cos(angle), s = Math.Sin(angle);
            Matrix3d wcsToUcs = ucsToWcs.Inverse();
            using (Transaction tr = doc.Database.TransactionManager.StartTransaction())
            {
                foreach (ObjectId id in _circleIds)
                {
                    Circle circle = tr.GetObject(id, OpenMode.ForRead, false) as Circle;
                    if (circle == null) continue;
                    Point3d centerUcs = circle.Center.TransformBy(wcsToUcs);
                    double dx = centerUcs.X - originUcs.X;
                    double dy = centerUcs.Y - originUcs.Y;
                    output.Add(new HoleRecord {
                        Id = id, Center = circle.Center, Radius = circle.Radius,
                        X = dx * c + dy * s, Y = -dx * s + dy * c
                    });
                }
                tr.Commit();
            }
            return output;
        }

        private List<HoleRecord> KeepSmallestConcentricCircle(List<HoleRecord> circles)
        {
            const double centerTolerance = 0.001;
            const double radiusTolerance = 0.001;
            return circles.Where(candidate => !circles.Any(other =>
                other.Id != candidate.Id &&
                Math.Abs(other.Center.X - candidate.Center.X) <= centerTolerance &&
                Math.Abs(other.Center.Y - candidate.Center.Y) <= centerTolerance &&
                other.Radius < candidate.Radius - radiusTolerance)).ToList();
        }

        private List<HoleRecord> LargestCirclePerCenter(List<HoleRecord> circles)
        {
            const double centerTolerance = 0.001;
            var representatives = new List<HoleRecord>();
            foreach (HoleRecord circle in circles)
            {
                int existing = representatives.FindIndex(other =>
                    Math.Abs(other.Center.X - circle.Center.X) <= centerTolerance &&
                    Math.Abs(other.Center.Y - circle.Center.Y) <= centerTolerance);
                if (existing < 0) representatives.Add(circle);
                else if (circle.Radius > representatives[existing].Radius) representatives[existing] = circle;
            }
            return representatives;
        }

        private List<HoleRecord> GroupAndTagByDiameter(List<HoleRecord> circles, string firstLetter)
        {
            const double diameterTolerance = 0.001;
            List<HoleRecord> sorted = circles.OrderBy(h => h.Radius * 2.0).ToList();
            var groups = new List<List<HoleRecord>>();
            foreach (HoleRecord circle in sorted)
            {
                if (groups.Count == 0 || Math.Abs(groups[groups.Count - 1][0].Radius * 2.0 - circle.Radius * 2.0) > diameterTolerance)
                    groups.Add(new List<HoleRecord>());
                groups[groups.Count - 1].Add(circle);
            }

            long groupNumber = LetterNumber(firstLetter);
            var result = new List<HoleRecord>();
            foreach (List<HoleRecord> group in groups)
            {
                if (_seqX.Checked) group.Sort((a, b) => { int v = a.X.CompareTo(b.X); return v != 0 ? v : a.Y.CompareTo(b.Y); });
                else if (_seqY.Checked) group.Sort((a, b) => { int v = a.Y.CompareTo(b.Y); return v != 0 ? v : a.X.CompareTo(b.X); });
                string prefix = Letters(groupNumber++);
                for (int i = 0; i < group.Count; i++)
                {
                    group[i].Tag = prefix + (i + 1).ToString(CultureInfo.InvariantCulture);
                    result.Add(group[i]);
                }
            }
            return result;
        }

        private static long LetterNumber(string letters)
        {
            long n = 0;
            foreach (char c in letters) n = checked(n * 26 + (c - 'A' + 1));
            return n;
        }

        private static string Letters(long number)
        {
            string value = "";
            while (number > 0)
            {
                number--;
                value = (char)('A' + (number % 26)) + value;
                number /= 26;
            }
            return value;
        }

        // Loads the CENTER linetype from the running CAD's own linetype files. No install
        // path or product year is hard-coded: the host is asked to resolve each file name
        // through its own support path first, then the folder of the running CAD process
        // is searched. If nothing loads, EnsureCenterLayer falls back to Continuous.
        private static readonly string[] LinetypeFileHints = { "acadiso.lin", "acad.lin" };

        private static void EnsureCenterLinetype(Database db)
        {
            bool loaded;
            using (Transaction check = db.TransactionManager.StartTransaction())
            {
                LinetypeTable table = (LinetypeTable)check.GetObject(db.LinetypeTableId, OpenMode.ForRead);
                loaded = table.Has("CENTER");
                check.Commit();
            }
            if (loaded) return;

            foreach (string name in LinetypeFileHints)
                if (TryLoadCenterLinetype(db, name)) return;

            string hostDirectory = HostDirectory();
            if (hostDirectory == null) return;
            foreach (string file in FindLinetypeFiles(hostDirectory))
                if (TryLoadCenterLinetype(db, file)) return;
        }

        private static bool TryLoadCenterLinetype(Database db, string file)
        {
            try { db.LoadLineTypeFile("CENTER", file); return true; }
            catch (System.Exception) { return false; }
        }

        private static string HostDirectory()
        {
            try
            {
                return Path.GetDirectoryName(System.Diagnostics.Process.GetCurrentProcess().MainModule.FileName);
            }
            catch (System.Exception) { return null; }
        }

        private static List<string> FindLinetypeFiles(string root)
        {
            var found = new List<string>();
            CollectLinetypeFiles(root, 0, found);
            found.Sort(delegate(string a, string b)
            {
                int byRank = LinetypeRank(a).CompareTo(LinetypeRank(b));
                return byRank != 0 ? byRank : String.Compare(a, b, StringComparison.OrdinalIgnoreCase);
            });
            if (found.Count > 25) found.RemoveRange(25, found.Count - 25);
            return found;
        }

        private static void CollectLinetypeFiles(string directory, int depth, List<string> output)
        {
            try
            {
                output.AddRange(Directory.GetFiles(directory, "*.lin"));
                if (depth >= 6) return;
                foreach (string child in Directory.GetDirectories(directory))
                    CollectLinetypeFiles(child, depth + 1, output);
            }
            catch (System.Exception) { }
        }

        private static int LinetypeRank(string file)
        {
            string name = Path.GetFileName(file);
            for (int i = 0; i < LinetypeFileHints.Length; i++)
                if (String.Equals(name, LinetypeFileHints[i], StringComparison.OrdinalIgnoreCase)) return i;
            return name.IndexOf("iso", StringComparison.OrdinalIgnoreCase) >= 0 ? 100 : 200;
        }

        private static ObjectId EnsureCenterLayer(Database db, Transaction tr)
        {
            const string layerName = "TPOS_CENTER";
            LayerTable layers = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForRead);
            LinetypeTable linetypes = (LinetypeTable)tr.GetObject(db.LinetypeTableId, OpenMode.ForRead);
            ObjectId centerType = linetypes.Has("CENTER") ? linetypes["CENTER"] : db.ContinuousLinetype;
            LayerTableRecord layer;
            if (layers.Has(layerName))
            {
                layer = (LayerTableRecord)tr.GetObject(layers[layerName], OpenMode.ForWrite);
            }
            else
            {
                layers.UpgradeOpen();
                layer = new LayerTableRecord { Name = layerName };
                layers.Add(layer);
                tr.AddNewlyCreatedDBObject(layer, true);
            }
            layer.Color = Autodesk.AutoCAD.Colors.Color.FromColorIndex(ColorMethod.ByAci, 1);
            layer.LinetypeObjectId = centerType;
            return layer.ObjectId;
        }

        private static ObjectId EnsureDatumLayer(Database db, Transaction tr)
        {
            const string layerName = "TPOS_DATUM";
            LayerTable layers = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForRead);
            LayerTableRecord layer;
            if (layers.Has(layerName))
            {
                layer = (LayerTableRecord)tr.GetObject(layers[layerName], OpenMode.ForWrite);
            }
            else
            {
                layers.UpgradeOpen();
                layer = new LayerTableRecord { Name = layerName };
                layers.Add(layer);
                tr.AddNewlyCreatedDBObject(layer, true);
            }
            layer.Color = Autodesk.AutoCAD.Colors.Color.FromColorIndex(ColorMethod.ByAci, 1);
            layer.LinetypeObjectId = db.ContinuousLinetype;
            return layer.ObjectId;
        }

        private static void AddDatumMarker(BlockTableRecord space, Transaction tr, Point3d origin,
            double angle, Matrix3d ucsToWcs, bool drawSymbol, bool drawArrows, ObjectId layerId)
        {
            Vector3d ucsX = Vector3d.XAxis.TransformBy(ucsToWcs).GetNormal();
            Vector3d ucsY = Vector3d.YAxis.TransformBy(ucsToWcs).GetNormal();
            Vector3d normal = Vector3d.ZAxis.TransformBy(ucsToWcs).GetNormal();
            Vector3d xAxis = (ucsX * Math.Cos(angle) + ucsY * Math.Sin(angle)).GetNormal();
            Vector3d yAxis = (-ucsX * Math.Sin(angle) + ucsY * Math.Cos(angle)).GetNormal();
            if (drawSymbol)
            {
                const double radius = 5.0;
                AddSolidQuadrantsHatch(space, tr, origin, xAxis, yAxis, normal, radius, layerId);
                AddDatumSymbolLine(space, tr, origin - xAxis * radius, origin + xAxis * radius, layerId);
                AddDatumSymbolLine(space, tr, origin - yAxis * radius, origin + yAxis * radius, layerId);
                Circle symbol = new Circle(origin, normal, radius)
                {
                    LayerId = layerId,
                    Color = Autodesk.AutoCAD.Colors.Color.FromColorIndex(ColorMethod.ByAci, 7)
                };
                space.AppendEntity(symbol);
                tr.AddNewlyCreatedDBObject(symbol, true);
            }
            if (!drawArrows) return;

            const double length = 30.0;
            const double headLength = 3.0;
            const double headHalfWidth = 1.5;
            Point3d xTip = origin + xAxis * length;
            Point3d yTip = origin + yAxis * length;
            AddLine(space, tr, origin, xTip, layerId);
            AddLine(space, tr, origin, yTip, layerId);
            AddLine(space, tr, xTip, xTip - xAxis * headLength + yAxis * headHalfWidth, layerId);
            AddLine(space, tr, xTip, xTip - xAxis * headLength - yAxis * headHalfWidth, layerId);
            AddLine(space, tr, yTip, yTip - yAxis * headLength + xAxis * headHalfWidth, layerId);
            AddLine(space, tr, yTip, yTip - yAxis * headLength - xAxis * headHalfWidth, layerId);
        }

        private static void AddSolidQuadrantsHatch(BlockTableRecord space, Transaction tr,
            Point3d origin, Vector3d xAxis, Vector3d yAxis, Vector3d normal,
            double radius, ObjectId layerId)
        {
            var boundaries = new List<Autodesk.AutoCAD.DatabaseServices.Polyline>();
            try
            {
                Matrix3d frame = Matrix3d.AlignCoordinateSystem(Point3d.Origin,
                    Vector3d.XAxis, Vector3d.YAxis, Vector3d.ZAxis,
                    origin, xAxis, yAxis, normal);
                foreach (double startAngle in new[] { 0.0, Math.PI })
                {
                    var boundary = new Autodesk.AutoCAD.DatabaseServices.Polyline();
                    boundary.AddVertexAt(0, new Point2d(0.0, 0.0), 0.0, 0.0, 0.0);
                    boundary.AddVertexAt(1, new Point2d(radius * Math.Cos(startAngle),
                        radius * Math.Sin(startAngle)), Math.Tan(Math.PI / 8.0), 0.0, 0.0);
                    double endAngle = startAngle + Math.PI / 2.0;
                    boundary.AddVertexAt(2, new Point2d(radius * Math.Cos(endAngle),
                        radius * Math.Sin(endAngle)), 0.0, 0.0, 0.0);
                    boundary.Closed = true;
                    boundary.LayerId = layerId;
                    boundary.TransformBy(frame);
                    space.AppendEntity(boundary);
                    tr.AddNewlyCreatedDBObject(boundary, true);
                    boundaries.Add(boundary);
                }

                using (var hatch = new Hatch())
                {
                    hatch.Associative = false;
                    hatch.SetHatchPattern(HatchPatternType.PreDefined, "SOLID");
                    hatch.LayerId = layerId;
                    hatch.Color = Autodesk.AutoCAD.Colors.Color.FromColorIndex(ColorMethod.ByAci, 7);
                    space.AppendEntity(hatch);
                    tr.AddNewlyCreatedDBObject(hatch, true);
                    foreach (Autodesk.AutoCAD.DatabaseServices.Polyline boundary in boundaries)
                        hatch.AppendLoop(HatchLoopTypes.Outermost,
                            new ObjectIdCollection { boundary.ObjectId });
                    hatch.EvaluateHatch(true);
                }
            }
            finally
            {
                foreach (Autodesk.AutoCAD.DatabaseServices.Polyline boundary in boundaries)
                {
                    if (!boundary.IsErased) boundary.Erase();
                    boundary.Dispose();
                }
            }
        }

        private static void AddDatumSymbolLine(BlockTableRecord space, Transaction tr,
            Point3d start, Point3d end, ObjectId layerId)
        {
            var line = new Line(start, end)
            {
                LayerId = layerId,
                Color = Autodesk.AutoCAD.Colors.Color.FromColorIndex(ColorMethod.ByAci, 7)
            };
            space.AppendEntity(line);
            tr.AddNewlyCreatedDBObject(line, true);
        }

        private static void AddCenterMark(BlockTableRecord space, Transaction tr, Point3d center, double half, ObjectId layerId)
        {
            AddLine(space, tr, new Point3d(center.X - half, center.Y, center.Z), new Point3d(center.X + half, center.Y, center.Z), layerId);
            AddLine(space, tr, new Point3d(center.X, center.Y - half, center.Z), new Point3d(center.X, center.Y + half, center.Z), layerId);
        }

        private static void AddTag(BlockTableRecord space, Transaction tr, Circle circle, string tag, double height)
        {
            Point3d center = circle.Center;
            var text = new DBText {
                Position = new Point3d(center.X + circle.Radius + height * 0.15,
                                       center.Y + circle.Radius + height * 0.15, center.Z),
                Height = height,
                TextString = tag,
                Layer = circle.Layer
            };
            space.AppendEntity(text);
            tr.AddNewlyCreatedDBObject(text, true);
        }

        private static void AddLine(BlockTableRecord space, Transaction tr, Point3d a, Point3d b, ObjectId layerId)
        {
            var line = new Line(a, b) { LayerId = layerId, Linetype = "BYLAYER" };
            space.AppendEntity(line);
            tr.AddNewlyCreatedDBObject(line, true);
        }

        private static Table BuildNativeTable(Database db, List<HoleRecord> holes, double[] widths,
            double textHeight, double rowHeight, int precision, bool includeRemark, bool bottomToTop,
            bool includePositionTitle, bool includeColumnHeaders, Matrix3d ucsToWcs)
        {
            int columns = includeRemark ? 5 : 4;
            int rowCount = holes.Count + (includePositionTitle ? 1 : 0) + (includeColumnHeaders ? 1 : 0);
            var table = new Table();
            table.TableStyle = db.Tablestyle;
            SetTableSize(table, rowCount, columns);
            table.Normal = Vector3d.ZAxis.TransformBy(ucsToWcs).GetNormal();
            table.Direction = Vector3d.XAxis.TransformBy(ucsToWcs).GetNormal();
            table.Position = Point3d.Origin;
            TryUnmergeRow(table, 0, columns);
            for (int r = 0; r < rowCount; r++)
            {
                table.SetRowHeight(r, rowHeight);
                for (int c = 0; c < columns; c++)
                {
                    table.SetTextHeight(r, c, textHeight);
                    table.SetAlignment(r, c, CellAlignment.MiddleCenter);
                    // Override per-cell text rotation inherited from styles in some drawings.
                    table.SetTextRotation(r, c, RotationAngle.Degrees000);
                }
            }
            for (int c = 0; c < columns; c++) table.SetColumnWidth(c, widths[c]);

            string[] headers = includeRemark
                ? new[] { "No.", "X", "Y", "DIA", "Remark" }
                : new[] { "No.", "X", "Y", "DIA" };
            int dataStart = bottomToTop ? 0 : (includePositionTitle ? 1 : 0) + (includeColumnHeaders ? 1 : 0);
            for (int i = 0; i < holes.Count; i++)
            {
                HoleRecord h = bottomToTop ? holes[holes.Count - 1 - i] : holes[i];
                int dataRow = dataStart + i;
                string[] values = includeRemark
                    ? new[] { h.Tag, F(h.X, precision), F(h.Y, precision), F(h.Radius * 2.0, precision), "" }
                    : new[] { h.Tag, F(h.X, precision), F(h.Y, precision), F(h.Radius * 2.0, precision) };
                for (int c = 0; c < columns; c++) table.SetTextString(dataRow, c, values[c]);
            }
            int headerRow = bottomToTop
                ? holes.Count
                : (includePositionTitle ? 1 : 0);
            if (includeColumnHeaders)
                for (int c = 0; c < columns; c++) table.SetTextString(headerRow, c, headers[c]);
            if (includePositionTitle)
            {
                int titleRow = bottomToTop ? rowCount - 1 : 0;
                table.SetTextString(titleRow, 0, "Table Of Circle Coordinates");
                MergeTitleRow(table, titleRow, columns);
            }
            table.GenerateLayout();
            return table;
        }

        // AutoCAD 2007 and older managed APIs have no Table.SetSize and no CellRange class (they appeared
        // later). These helpers use the newer members when the installed API has them and otherwise fall
        // back to the older members, found by reflection so the same source compiles against both.
        private static void SetTableSize(Table table, int rows, int columns)
        {
            System.Type t = typeof(Table);
            System.Reflection.MethodInfo setSize = t.GetMethod("SetSize", new System.Type[] { typeof(int), typeof(int) });
            if (setSize != null) { setSize.Invoke(table, new object[] { rows, columns }); return; }
            string[] rowNames = { "NumRows", "Rows" };
            string[] colNames = { "NumColumns", "Columns" };
            bool rowsSet = false, colsSet = false;
            foreach (string n in rowNames)
            {
                System.Reflection.PropertyInfo p = t.GetProperty(n);
                if (p != null && p.CanWrite && p.PropertyType == typeof(int)) { p.SetValue(table, rows, null); rowsSet = true; break; }
            }
            foreach (string n in colNames)
            {
                System.Reflection.PropertyInfo p = t.GetProperty(n);
                if (p != null && p.CanWrite && p.PropertyType == typeof(int)) { p.SetValue(table, columns, null); colsSet = true; break; }
            }
            if (!rowsSet || !colsSet)
                throw new System.InvalidOperationException("This AutoCAD version's Table class has neither SetSize nor writable NumRows/NumColumns; the table size cannot be set.");
        }

        // Builds the argument for MergeCells/UnmergeCells: a CellRange when the API has that class,
        // otherwise null (the caller then tries the older (row, column, row, column) overloads).
        private static object MakeCellRange(Table table, int row, int columns)
        {
            System.Type rangeType = typeof(Table).Assembly.GetType("Autodesk.AutoCAD.DatabaseServices.CellRange");
            if (rangeType == null) return null;
            System.Reflection.MethodInfo create = rangeType.GetMethod("Create",
                new System.Type[] { typeof(Table), typeof(int), typeof(int), typeof(int), typeof(int) });
            if (create == null) return null;
            return create.Invoke(null, new object[] { table, row, 0, row, columns - 1 });
        }

        private static bool InvokeMerge(Table table, string method, int row, int columns)
        {
            System.Type t = typeof(Table);
            object range = MakeCellRange(table, row, columns);
            if (range != null)
            {
                System.Reflection.MethodInfo m = t.GetMethod(method, new System.Type[] { range.GetType() });
                if (m != null) { m.Invoke(table, new object[] { range }); return true; }
            }
            System.Reflection.MethodInfo legacy = t.GetMethod(method,
                new System.Type[] { typeof(int), typeof(int), typeof(int), typeof(int) });
            if (legacy != null) { legacy.Invoke(table, new object[] { row, 0, row, columns - 1 }); return true; }
            return false;
        }

        // The native table merges its first row by default. That row is only the title row in
        // top-to-bottom order, so every direction starts from a known (unmerged) state and the
        // real title row is merged explicitly, whichever row it is.
        private static void TryUnmergeRow(Table table, int row, int columns)
        {
            try { InvokeMerge(table, "UnmergeCells", row, columns); }
            catch (System.Exception) { /* the row was not merged on this host */ }
        }

        private static void MergeTitleRow(Table table, int row, int columns)
        {
            try
            {
                if (!InvokeMerge(table, "MergeCells", row, columns))
                    System.Diagnostics.Debug.WriteLine("TPOS: this AutoCAD version has no MergeCells; the title row is left unmerged.");
            }
            catch (System.Exception)
            {
                // Some hosts reject merging a range that is already merged: reset it, then merge again.
                TryUnmergeRow(table, row, columns);
                InvokeMerge(table, "MergeCells", row, columns);
            }
        }

        private static string F(double value, int precision)
        {
            return value.ToString("F" + precision, CultureInfo.InvariantCulture);
        }

        private static double ReadNumber(TextBox box, string name)
        {
            double value;
            if (!Double.TryParse(box.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out value))
                throw new ArgumentException(name + " must be numeric.");
            return value;
        }

        private static double ReadPositive(TextBox box, string name)
        {
            double value = ReadNumber(box, name);
            if (value <= 0) throw new ArgumentException(name + " must be greater than zero.");
            return value;
        }

        private void SetStatus(string message)
        {
            if (InvokeRequired) { BeginInvoke(new Action<string>(SetStatus), message); return; }
            _status.Text = message;
        }
    }
}
