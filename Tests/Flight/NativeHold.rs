
#[test]
fn stationary_long_press_lifts_at_the_same_point() {
    let point = (25000, 32000);
    let steps = drag_steps(point, point, 704 / 16, 16);
    let mut elapsed = 0;
    for (index, step) in steps.iter().enumerate() {
        match step {
            Touch::Wait(delay) => elapsed += delay,
            Touch::At(contacts) => {
                assert_eq!(contacts.len(), 1);
                let finger = &contacts[0];
                assert_eq!((finger.x, finger.y), point);
                assert_eq!(finger.touching, index + 1 < steps.len());
            }
        }
    }
    assert!(matches!(steps.last(), Some(Touch::At(_))));
    assert_eq!(elapsed, 704);
}
